import AppKit
import HarborKit

/// Builds the app-owned part of the Dock menu. macOS appends its system items.
final class DockMenuController: NSObject, NSMenuItemValidation {
    struct Entry {
        let window: NSWindow
        let title: String
        var tabID: UUID?
        var isSelected = true
        var selectTab: (() -> Void)?
        var image: NSImage?
        var remoteMinimized = false
        var focusRemote: (() -> Void)?
    }
    private final class WindowTarget {
        weak var window: NSWindow?
        let tabID: UUID?
        init(_ entry: Entry) { window = entry.window; tabID = entry.tabID }
    }
    private let windows: () -> [Entry]
    private let newWindow: () -> Void
    private let activate: (NSWindow) -> Void
    private weak var lastKeyWindow: NSWindow?
    // Hidden windows remain available; truly closed windows must not be revived,
    // even if an owner still retains them. Weak membership permits address reuse.
    private let closedWindows = NSHashTable<NSWindow>.weakObjects()
    private var observers: [NSObjectProtocol] = []

    init(windows: @escaping () -> [Entry], newWindow: @escaping () -> Void,
         activate: @escaping (NSWindow) -> Void = DockMenuController.activateWindow) {
        self.windows = windows; self.newWindow = newWindow; self.activate = activate
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification,
            object: nil, queue: .main) { [weak self] note in
            guard let self, let window = note.object as? NSWindow else { return }
            let root = Self.rootWindow(window)
            if self.entries.contains(where: { $0.window === root }) { self.lastKeyWindow = root }
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification,
            object: nil, queue: .main) { [weak self] note in
            guard let self, let window = note.object as? NSWindow else { return }
            self.closedWindows.add(window)
            if self.lastKeyWindow === window { self.lastKeyWindow = nil }
        })
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private var entries: [Entry] {
        var seen = [ObjectIdentifier: Set<UUID?>]()
        return windows().filter {
            !closedWindows.contains($0.window) &&
                seen[ObjectIdentifier($0.window), default: []].insert($0.tabID).inserted
        }
    }
    private static func rootWindow(_ window: NSWindow) -> NSWindow {
        var root = window
        while let parent = root.sheetParent { root = parent }
        return root
    }
    static func activateWindow(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        var front = window
        while let sheet = front.attachedSheet { front = sheet }
        if front !== window { front.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func raiseVisibleSession(in app: NSApplication) -> Bool {
        let sessions = Set(entries.filter { !$0.remoteMinimized }.map { ObjectIdentifier($0.window) })
        guard let window = app.orderedWindows.first(where: {
            sessions.contains(ObjectIdentifier($0)) && $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace
        }) else { return false }
        activate(window)
        return true
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let entries = entries
        let active = NSApp.keyWindow.map(Self.rootWindow)
        let selected = entries.first { $0.window === active }?.window
            ?? entries.first { $0.window === lastKeyWindow }?.window
            ?? entries.first { $0.window === NSApp.mainWindow }?.window
        let titles = entries.map { $0.title.isEmpty ? "Harbor" : $0.title }
        let counts = Dictionary(titles.map { ($0, 1) }, uniquingKeysWith: +)
        var occurrences: [String: Int] = [:]
        var usedTitles = Set(titles)
        for (entry, title) in zip(entries, titles) {
            var label = title
            if counts[title, default: 0] > 1 {
                var ordinal = occurrences[title, default: 0] + 1
                label = "\(title) (\(ordinal))"
                while usedTitles.contains(label) { ordinal += 1; label = "\(title) (\(ordinal))" }
                occurrences[title] = ordinal
                usedTitles.insert(label)
            }
            let item = NSMenuItem(title: label, action: #selector(switchWindow(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = WindowTarget(entry)
            item.toolTip = title
            item.state = entry.window.isMiniaturized || entry.remoteMinimized ? .mixed :
                (entry.window === selected && entry.isSelected ? .on : .off)
            if let image = entry.image?.copy() as? NSImage {
                image.size = NSSize(width:16,height:16)
                item.image = image
            }
            item.mixedStateImage = NSImage(systemSymbolName: "diamond", accessibilityDescription: nil)
            menu.addItem(item)
        }
        if !entries.isEmpty { menu.addItem(.separator()) }
        let create = NSMenuItem(title: L("新建窗口"), action: #selector(createWindow(_:)), keyEquivalent: "")
        create.identifier = NSUserInterfaceItemIdentifier("dock-new-window")
        create.target = self; menu.addItem(create)
        return menu
    }
    private func liveEntry(for item: NSMenuItem) -> Entry? {
        guard let target = item.representedObject as? WindowTarget, let window = target.window else { return nil }
        return entries.first { $0.window === window && $0.tabID == target.tabID }
    }
    @objc private func switchWindow(_ item: NSMenuItem) {
        guard let entry = liveEntry(for: item) else { return }
        entry.selectTab?()
        if let focus = entry.focusRemote {
            NSApp.unhide(nil)
            focus()
            NSApp.activate(ignoringOtherApps:true)
        } else { activate(entry.window) }
    }
    @objc private func createWindow(_ item: NSMenuItem) { newWindow() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(switchWindow(_:)) || liveEntry(for: item) != nil
    }
}
