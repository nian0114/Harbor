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
        Theme.dyn(hovering ? "hover-bg" : "card").setFill(); dirtyRect.fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard hasBottomSeparator else { return }
        Theme.rowLine.color.setFill()
        NSRect(x: 0, y: isFlipped ? bounds.maxY-1 : bounds.minY, width: bounds.width, height: 1).fill()
    }
}

final class KnownToolButton: FocusVisibleButton, TactileTarget {
    var tactileStyle: TactileStyle { .icon }
    var iconName: String { didSet { restyle(animated:true) } }
    var selected = false { didSet { restyle(animated:true) } }
    override var isEnabled: Bool { didSet { restyle(animated:false) } }
    private var hovering = false
    private lazy var colors = ControlColorMotion(in:self)
    init(icon: String, title: String) {
        iconName = icon
        super.init(frame: .zero)
        isBordered = false; imagePosition = .imageOnly
        wantsLayer = true; layer?.cornerRadius = 7
        (cell as? NSButtonCell)?.highlightsBy = []
        toolTip = title; setAccessibilityLabel(title)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        restyle(animated:false)
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { hovering = true; restyle(animated:true) }
    override func mouseExited(with event: NSEvent) { hovering = false; restyle(animated:true) }
    private func restyle(animated:Bool) {
        colors.set([selected || (hovering && isEnabled) ? Theme.btn.color : .clear,
                    Theme.dyn(selected ? "text" : "text2").withAlphaComponent(isEnabled ? 1 : 0.45)],animated:animated)
        // Keep the native button's image metadata while draw(_:) uses the
        // interpolated tint. State changes must not replace target/action.
        image = hbIcon(iconName, size: 16, tint: Theme.dyn(selected ? "text" : "text2"))
        needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        let palette = colors.colors; guard palette.count == 2 else { return }
        palette[0].setFill(); NSBezierPath(roundedRect:bounds,xRadius:7,yRadius:7).fill()
        hbIcon(iconName,size:16,tint:palette[1]).draw(in:NSRect(x:bounds.midX-8,y:bounds.midY-8,width:16,height:16))
    }
}

final class KnownHostCard: ScopedToolTipControl {
    private static let nameFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL), let graphics = CGFont(provider) else { return base }
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): 600]] as CFDictionary)
        return CTFontCreateWithGraphicsFont(graphics, 13.5, nil, descriptor) as NSFont
    }()
    let recordID: String
    let host: String
    let nameLabel = vLabel("")
    let tile = NSView()
    let deleteButton = VIconBtn(icon: "trash", kind: .del, role: .knownCard)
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
        nameLabel.stringValue = host; nameLabel.font = Self.nameFont
        (nameLabel as? InheritingTextField)?.usesGrayscaleText = true
        nameLabel.attributedStringValue = vSystemText(host, font: Self.nameFont,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 13.5) ?? Self.nameFont,
            breakMode: .byTruncatingMiddle)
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
        vApplySurfaceShadow(self)
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        restyle()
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
        focused = next; restyle()
    }
    override func becomeFirstResponder() -> Bool { focused = true; restyle(); return true }
    override func resignFirstResponder() -> Bool { focused = false; restyle(); return true }
    override func mouseEntered(with event: NSEvent) { hovering = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovering = false; refreshFocus(); restyle() }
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
    private func restyle() {
        let show = hovering || focused
        layer?.hbBorderResolver = { [weak self] in
            Theme.c(self?.hovering == true ? "lineStrong" : "line").color.cgColor
        }
        // The final .icon-btn transition overrides .known-del and excludes
        // opacity. Visibility must match the live hit target immediately.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        deleteButton.layer?.removeAnimation(forKey: "opacity")
        deleteButton.alphaValue = show ? 1 : 0
        CATransaction.commit()
        deleteButton.setAccessibilityHidden(!show)
    }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 15, y: (bounds.height-42)/2, width: 42, height: 42)
        deleteButton.frame = NSRect(x: bounds.width-15-28, y: (bounds.height-28)/2, width: 28, height: 28)
        let nameHeight = TableBodyTypography.size(nameLabel.attributedStringValue).height
        nameLabel.frame = nameLabel.frame(forAlignmentRect: NSRect(x: 71, y: (bounds.height-nameHeight)/2,
            width: max(0, deleteButton.frame.minX-14-71), height: nameHeight))
        vUpdateSurfaceShadow(self, radius: 12)
    }
}

final class KnownHostListCell: NSView {
    private let tile = NSView()
    let label: NSTextField
    init(host: String) {
        label = ToolTextLabel(host, role: .bold, horizontalPadding: 0)
        super.init(frame: .zero)
        tile.wantsLayer = true; tile.layer?.cornerRadius = 7; tile.layer?.hbBg = "blue"
        let icon = NSImageView(image: hbIcon("fingerprint", size: 13, tint: .white))
        icon.frame = NSRect(x: 6.5, y: 6.5, width: 13, height: 13)
        tile.addSubview(icon); addSubview(tile); addSubview(label)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 14, y: (bounds.height-26)/2, width: 26, height: 26)
        let height = TableBodyTypography.size(label.attributedStringValue).height
        label.frame = label.frame(forAlignmentRect: NSRect(x: 48, y: (bounds.height-height)/2,
            width: max(0, bounds.width-62), height: height))
    }
}
