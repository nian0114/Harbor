import AppKit
import HarborKit

/// .field input/select wrapper. Observe first responder rather than taking
/// over the control's delegate, which owns validation and native editing.
class ModalFieldBox: NSView {
    private let halo = CALayer()
    var focusCornerRadius: CGFloat=8 {
        didSet {
            layer?.cornerRadius=focusCornerRadius
            halo.cornerRadius=focusCornerRadius+3
            allowFocusOverflow()
        }
    }
    /// nil follows the skin's accent-ring. Zero suppresses the ring for the
    /// SFTP search subclass, whose focus is drawn as an underline instead.
    var focusRingAlpha: CGFloat? { didSet { bindHaloColor() } }
    private var windowObserver: NSObjectProtocol?
    private var editingObservers: [NSObjectProtocol] = []
    private(set) var isInputFocused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.hbBg = "inputBg"
        layer?.hbBorder = "line"
        halo.cornerRadius = 11
        halo.borderWidth = 3
        halo.actions = ["borderColor": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull()]
        bindHaloColor()
        halo.isHidden = true
        layer?.addSublayer(halo)
        allowFocusOverflow()
        for name in [NSControl.textDidBeginEditingNotification, NSControl.textDidEndEditingNotification] {
            editingObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let self, let field = notification.object as? NSView,
                      field.window === self.window else { return }
                // AppKit reuses one field editor. Begin/end notifications may
                // arrive while its ownership is changing, or after drawing has
                // already observed the new owner. Never infer focus from the
                // notification alone; resolve it again once the handoff ends.
                self.updateFocus()
                DispatchQueue.main.async { [weak self] in self?.updateFocus() }
            })
        }
    }
    required init?(coder: NSCoder) { nil }
    private func allowFocusOverflow() {
        // AppKit enables view/layer clipping when cornerRadius is assigned.
        // Restore overflow after corner setup so the3pt spread stays outside.
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
    }
    private func bindHaloColor() {
        halo.hbBorderResolver = { [weak self] in
            guard let self else { return nil }
            let color = Theme.c("accent-ring")
            return (self.focusRingAlpha.map { color.withAlpha(Double($0)) } ?? color).color.cgColor
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        windowObserver = nil
        if let window {
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification,
                object: window, queue: .main) { [weak self] _ in self?.updateFocus() }
        }
        updateFocus()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
    override func viewWillDraw() {
        updateFocus()
        super.viewWillDraw()
    }
    override func layout() {
        super.layout()
        updateFocus()
        halo.frame = bounds.insetBy(dx: -3, dy: -3)
    }
    static func refreshFocus(in window: NSWindow) {
        func refresh(_ view: NSView) {
            (view as? ModalFieldBox)?.updateFocus()
            view.subviews.forEach(refresh)
        }
        if let content = window.contentView { refresh(content) }
    }
    private func updateFocus() {
        guard let window,let responder = window.firstResponder else { applyFocus(false); return }
        let owner: NSView?
        if let editor = responder as? NSTextView,editor.isFieldEditor {
            owner = editor.delegate as? NSView
        } else { owner = responder as? NSView }
        guard let owner,owner.window === window,!owner.isHiddenOrHasHiddenAncestor,
              (owner as? NSControl)?.isEnabled != false else { applyFocus(false); return }
        applyFocus(owner === self || owner.isDescendant(of:self))
    }
    private func applyFocus(_ focused: Bool) {
        guard focused != isInputFocused else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        isInputFocused = focused
        focusDidChange(focused)
        needsDisplay = true
        CATransaction.commit()
    }
    /// Subclasses may paint their own focus appearance without taking over editing.
    func focusDidChange(_ focused:Bool) {
        layer?.hbBorder = focused ? "blue" : "line"
        halo.isHidden = !focused
    }
    deinit {
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        editingObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}
