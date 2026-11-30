import AppKit
import HarborKit

/// Match the compact prototype prompt while preserving multiline paste.
final class KnownImportTextView: NSTextView {
    var onSubmit: (() -> Void)?
    override func insertNewline(_ sender: Any?) {
        guard let onSubmit, !hasMarkedText(), NSApp.currentEvent?.modifierFlags.contains(.shift) != true else {
            super.insertNewline(sender); return
        }
        onSubmit()
    }
}

/// Plain NSTableView styles do not reliably call drawSeparator(in:).
final class KnownHostTableRowView: NSTableRowView {
    var hasBottomSeparator = true
    private var hovering = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func drawBackground(in dirtyRect: NSRect) {
        (hovering ? Theme.RGBA(0xf6f9fc).color : Theme.dyn("card")).setFill(); dirtyRect.fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard hasBottomSeparator else { return }
        Theme.rowLine.color.setFill()
        NSRect(x: 0, y: isFlipped ? bounds.maxY-1 : bounds.minY, width: bounds.width, height: 1).fill()
    }
}

final class KnownToolButton: NSButton {
    var iconName: String { didSet { restyle() } }
    var selected = false { didSet { restyle() } }
    private var hovering = false
    init(icon: String, title: String) {
        iconName = icon
        super.init(frame: .zero)
        isBordered = false; imagePosition = .imageOnly
        wantsLayer = true; layer?.cornerRadius = 7
        (cell as? NSButtonCell)?.highlightsBy = []
        toolTip = title; setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { hovering = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovering = false; restyle() }
    private func restyle() {
        layer?.hbBgResolver = { [weak self] in
            guard let self else { return nil }
            return (self.selected || self.hovering ? Theme.btn : Theme.RGBA(0, 0)).color.cgColor
        }
        image = hbIcon(iconName, size: 16, tint: Theme.dyn(selected ? "text" : "text2"))
    }
}

final class KnownHostCard: NSControl {
    let recordID: String
    let host: String
    let nameLabel = vLabel("")
    let tile = NSView()
    let deleteButton = VIconBtn(icon: "trash", kind: .del)
    var onOpen: (() -> Void)?
    private(set) var hovering = false
    private var focusObserver: NSObjectProtocol?
    private var focused = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(id: String, host: String, onDelete: @escaping () -> Void) {
        recordID = id; self.host = host
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = 12; layer?.borderWidth = 1
        layer?.hbBg = "card"
        setAccessibilityElement(true); setAccessibilityRole(.button)
        setAccessibilityIdentifier("known-card-" + id); setAccessibilityLabel(host)
        setAccessibilityHelp(L("查看指纹详情")); toolTip = L("查看指纹详情")
        nameLabel.stringValue = host; nameLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle; nameLabel.toolTip = host
        tile.wantsLayer = true; tile.layer?.cornerRadius = 11; tile.layer?.hbBg = "blue"
        let icon = NSImageView(image: hbIcon("fingerprint", size: 23, tint: .white))
        icon.frame = NSRect(x: 9.5, y: 9.5, width: 23, height: 23); tile.addSubview(icon)
        deleteButton.setAccessibilityIdentifier("known-delete-" + id)
        deleteButton.setAccessibilityLabel(String(format: L("删除 %@"), host))
        deleteButton.toolTip = L("删除条目"); deleteButton.onTap = onDelete
        [tile, nameLabel, deleteButton].forEach { addSubview($0) }
        deleteButton.alphaValue = 0
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        restyle(animated: false)
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) } }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        focusObserver = nil
        if let window {
            focusObserver = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in self?.refreshFocus() }
        }
        refreshFocus()
    }
    private func refreshFocus() {
        let next = (window?.firstResponder as? NSView).map { $0 === self || $0.isDescendant(of: self) } ?? false
        guard focused != next else { return }
        focused = next; restyle(animated: true)
    }
    override func becomeFirstResponder() -> Bool { focused = true; restyle(animated: true); return true }
    override func resignFirstResponder() -> Bool { focused = false; restyle(animated: true); return true }
    override func mouseEntered(with event: NSEvent) { hovering = true; restyle(animated: true) }
    override func mouseExited(with event: NSEvent) { hovering = false; refreshFocus(); restyle(animated: true) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); onOpen?() }
    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode) { onOpen?() } else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool { onOpen?(); return true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if deleteButton.alphaValue > 0.01, hit === deleteButton || hit.isDescendant(of: deleteButton) { return hit }
        return self
    }
    private func restyle(animated: Bool) {
        let show = hovering || focused
        layer?.hbBorderResolver = { [weak self] in
            Theme.RGBA(self?.hovering == true ? 0xc9d4e2 : 0xe3e8ef).color.cgColor
        }
        let shadow = NSShadow()
        shadow.shadowColor = Theme.RGBA(0x19233c, hovering ? 0.09 : 0.05).color
        shadow.shadowBlurRadius = hovering ? 14 : 2
        shadow.shadowOffset = NSSize(width: 0, height: hovering ? 4 : 1)
        self.shadow = shadow
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        if animated, window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18; context.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
                deleteButton.animator().alphaValue = show ? 1 : 0
            }
        } else { deleteButton.alphaValue = show ? 1 : 0 }
        deleteButton.setAccessibilityHidden(!show)
    }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 15, y: (bounds.height-42)/2, width: 42, height: 42)
        deleteButton.frame = NSRect(x: bounds.width-15-28, y: (bounds.height-28)/2, width: 28, height: 28)
        nameLabel.frame = nameLabel.frame(forAlignmentRect: NSRect(x: 71, y: (bounds.height-18)/2, width: max(0, deleteButton.frame.minX-14-71), height: 18))
        vUpdateSurfaceShadow(self, radius: 12)
    }
}

final class KnownHostListCell: NSView {
    private let tile = NSView()
    let label: NSTextField
    init(host: String) {
        label = vLabel(host, bold: true)
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 13, weight: .bold); label.toolTip = host
        tile.wantsLayer = true; tile.layer?.cornerRadius = 7; tile.layer?.hbBg = "blue"
        let icon = NSImageView(image: hbIcon("fingerprint", size: 13, tint: .white))
        icon.frame = NSRect(x: 6.5, y: 6.5, width: 13, height: 13)
        tile.addSubview(icon); addSubview(tile); addSubview(label)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 14, y: (bounds.height-26)/2, width: 26, height: 26)
        label.frame = label.frame(forAlignmentRect: NSRect(x: 48, y: (bounds.height-16)/2, width: max(0, bounds.width-62), height: 16))
    }
}
