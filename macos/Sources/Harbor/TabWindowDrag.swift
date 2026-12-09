import AppKit
import HarborKit

/// AppKit keeps mouse capture with the original cell. Resolve destinations in
/// screen coordinates without changing key windows until the handoff commits.
final class TabWindowDrag {
    private enum Destination {
        case local, window(MainWindow,Int), newWindow(NSPoint), blocked
    }
    private weak var source:MainWindow?
    private let tab:TermTab
    private weak var target:MainWindow?
    private var preview:TabDragPreview?
    private var lastBlocked = false, lastWasWindow = false
    private(set) var isExternal = false
    init(source:MainWindow,tab:TermTab) { self.source = source; self.tab = tab }

    static func isDetached(_ point:NSPoint,from frame:NSRect) -> Bool {
        !frame.insetBy(dx:-16,dy:-16).contains(point)
    }
    static func newWindowFrame(at point:NSPoint,size:NSSize,visibleFrame:NSRect) -> NSRect {
        let width = min(size.width,visibleFrame.width), height = min(size.height,visibleFrame.height)
        return NSRect(x:min(max(point.x-160,visibleFrame.minX),visibleFrame.maxX-width),
            y:min(max(point.y+26-height,visibleFrame.minY),visibleFrame.maxY-height),width:width,height:height)
    }
    private func destination(for event:NSEvent) -> Destination {
        guard let source,event.window === source,source.isVisible,!source.isMiniaturized,
              source.attachedSheet == nil,tab.closable,source.tabs.contains(where: { $0 === tab }) else { return .blocked }
        let point = source.convertPoint(toScreen:event.locationInWindow)
        var number = NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0)
        if let preview,number == preview.windowNumber {
            number = NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:number)
        }
        if let front = NSApp.orderedWindows.first(where: { $0.windowNumber == number }) {
            guard let window = front as? MainWindow else { return .blocked }
            if window === source { return .local }
            guard window.isVisible,!window.isMiniaturized,window.attachedSheet == nil,
                  let index = window.strip.windowInsertionIndex(at:window.convertPoint(fromScreen:point)) else { return .blocked }
            return .window(window,index)
        }
        if Self.isDetached(point,from:source.frame) { return .newWindow(point) }
        // A foreign application covering the source cannot become a local
        // reorder/merge target merely because our own hit test sees through it.
        return number > 0 && source.frame.contains(point) ? .blocked : .local
    }
    @discardableResult func update(with event:NSEvent) -> Bool {
        let destination = destination(for:event)
        target?.strip.showWindowInsertion(nil); target = nil
        lastBlocked = false; lastWasWindow = false
        let hint:String
        switch destination {
        case .local:
            if isExternal { source?.strip.setTerminalDragSource(nil) }
            isExternal = false; preview?.orderOut(nil); return false
        case .window(let window,let index):
            target = window; lastWasWindow = true; window.strip.showWindowInsertion(index)
            hint = L("松开移至此窗口的标签栏")
        case .newWindow: hint = L("松开将标签页移至新窗口")
        case .blocked: lastBlocked = true; hint = L("此处不能放置标签页")
        }
        isExternal = true
        if let source {
            source.clearTabDockPresentation(); source.workspaceDragCursor.begin(in:source)
            source.strip.setTerminalDragSource(tab.id)
            if preview == nil { preview = TabDragPreview() }
            preview?.show(title:tab.title,hint:hint,at:source.convertPoint(toScreen:event.locationInWindow))
        }
        return true
    }
    /// False leaves existing in-window reordering and Workspace docking intact.
    @discardableResult func finish(with event:NSEvent) -> Bool {
        let destination = destination(for:event)
        defer { cancel() }
        guard !lastBlocked,let source else { return true }
        if case .local = destination { return isExternal }
        switch destination {
        case .window(let window,let index):
            guard lastWasWindow,target === window else { return true }
            _ = source.moveTab(tab,to:window,at:index)
        case .newWindow(let point):
            // Closing/covering a hovered destination is not an implicit request
            // for a new window; a fresh move must explicitly revalidate it.
            guard isExternal,!lastWasWindow,let app = NSApp.delegate as? App else { return true }
            let window = app.newSessionWindow(at:point)
            if !source.moveTab(tab,to:window,at:window.tabs.count) { window.close() }
        case .blocked,.local: break
        }
        return true
    }
    func cancel() {
        target?.strip.showWindowInsertion(nil); target = nil
        preview?.orderOut(nil); preview?.close(); preview = nil
        isExternal = false
    }
    deinit { cancel() }
}

private final class TabDragPreview:NSPanel {
    private let titleLabel = NSTextField(labelWithString:"")
    private let hintLabel = NSTextField(labelWithString:"")
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
    init() {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear
        ignoresMouseEvents = true; hasShadow = true; level = .floating; hidesOnDeactivate = true
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        let surface = NSVisualEffectView()
        surface.material = .popover; surface.state = .active; surface.blendingMode = .behindWindow
        surface.wantsLayer = true; surface.layer?.cornerRadius = 9; surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 1.5; surface.layer?.hbBorder = "blue"
        titleLabel.font = .systemFont(ofSize:12.5,weight:.semibold); titleLabel.hbText = "text"
        hintLabel.font = .systemFont(ofSize:11); hintLabel.hbText = "text2"
        for label in [titleLabel,hintLabel] { label.lineBreakMode = .byTruncatingTail; surface.addSubview(label) }
        contentView = surface
    }
    required init?(coder:NSCoder) { nil }
    func show(title:String,hint:String,at point:NSPoint) {
        titleLabel.stringValue = title; hintLabel.stringValue = hint
        let width = min(420,max(180,max(titleLabel.intrinsicContentSize.width,hintLabel.intrinsicContentSize.width)+26))
        setFrame(NSRect(x:point.x+12,y:point.y+16-54,width:width,height:54),display:false)
        titleLabel.frame = NSRect(x:13,y:29,width:width-26,height:17)
        hintLabel.frame = NSRect(x:13,y:10,width:width-26,height:15)
        orderFront(nil)
    }
}
