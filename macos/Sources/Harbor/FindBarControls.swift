import AppKit
import HarborKit

/// .find-bar input has a border-only focus state, without a form halo.
final class FindFieldBox: NSView {
    weak var input: NSTextField?
    private var theme = TermTheme.for("harbor")
    private var observer: NSObjectProtocol?
    private(set) var isInputFocused = false
    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer = true; layer?.cornerRadius = 7; layer?.borderWidth = 1
        setAccessibilityIdentifier("find-input-box")
        applyTheme(theme)
    }
    required init?(coder:NSCoder) { nil }
    func applyTheme(_ value:TermTheme) { theme = value; refreshFocus() }
    func refreshFocus() {
        let responder = window?.firstResponder
        isInputFocused = responder != nil && (input?.currentEditor() === responder || input === responder)
        let background = theme.line.color.cgColor
        let border = (isInputFocused ? Theme.blue.color : theme.border.color).cgColor
        guard let layer, layer.backgroundColor != background || layer.borderColor != border else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.backgroundColor = background
        layer.borderColor = border
        CATransaction.commit()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }; observer = nil
        if let window {
            observer = NotificationCenter.default.addObserver(forName:NSWindow.didUpdateNotification,object:window,queue:.main) { [weak self] _ in self?.refreshFocus() }
        }
        refreshFocus()
    }
    override func viewWillDraw() { refreshFocus(); super.viewWillDraw() }
    override func layout() { super.layout(); refreshFocus() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}

/// Native button input/Space semantics with .find-bar .icon-btn paint rules.
final class FindIconButton: FocusVisibleButton {
    private(set) var hovering = false
    private var theme = TermTheme.for("harbor")
    private let icon: String
    init(icon:String, label:String, target:AnyObject, action:Selector, id:String) {
        self.icon = icon
        super.init(frame:.zero)
        self.target = target; self.action = action
        setAccessibilityIdentifier(id); setAccessibilityLabel(label); toolTip = label
        isBordered = false; bezelStyle = .regularSquare; wantsLayer = true
        layer?.cornerRadius = 7
        (cell as? NSButtonCell)?.highlightsBy = []
        if icon != "x" {
            title = icon == "up" ? "↑" : "↓"
            font = NSFont(name:"Arial",size:15) ?? .systemFont(ofSize:15)
            imagePosition = .noImage
        } else { imagePosition = .imageOnly }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self))
        applyTheme(theme)
    }
    required init?(coder:NSCoder) { nil }
    override var acceptsFirstResponder:Bool { true }
    override var intrinsicContentSize:NSSize { NSSize(width:icon == "x" ? 29 : 23.5,height:29) }
    func applyTheme(_ value:TermTheme) { theme = value; restyle() }
    override func mouseEntered(with event:NSEvent) { hovering = true; restyle() }
    override func mouseExited(with event:NSEvent) { hovering = false; restyle() }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = hovering ? theme.line.color.cgColor : nil
        if icon == "x" { image = hbIcon("x",size:13,tint:theme.title.color) }
        else { attributedTitle = NSAttributedString(string:title,attributes:[.font:font ?? NSFont.systemFont(ofSize:15),.foregroundColor:theme.title.color]) }
        CATransaction.commit(); needsDisplay = true
    }
}
