import AppKit
import CoreText
import QuartzCore
import HarborKit

/// Effective desktop .modal geometry; native windows keep their own shadow.
enum ModalLayout {
    static let borderWidth: CGFloat = 1
    static let width: CGFloat = 540
    static let headerTop: CGFloat = 16
    static let horizontal: CGFloat = 22
    static let headerBottom: CGFloat = 12
    // The HTML button's Arial16 normal line is18pt, plus4pt padding per side.
    static let closeSize = NSSize(width: 29, height: 26)
    static let headerHeight: CGFloat = headerTop + closeSize.height + headerBottom
    static let bodySpacing: CGFloat = 13
    static let bodyInsets = NSEdgeInsets(top: 16, left: 22, bottom: 16, right: 22)

    static func size(preferred: NSSize, available: NSSize) -> NSSize {
        NSSize(width: min(preferred.width, floor(available.width * (preferred.width >= 640 ? 0.94 : 0.92))),
               height: min(preferred.height, floor(available.height * 0.86)))
    }
}

/// HTML buttons use Arial plus a public CJK fallback, rather than the
/// system UI font/cell padding. Keep this calibration scoped to modal actions.
final class ModalFooterButton: HBtn {
    var onMetricsChange: (() -> Void)?
    override var sm: Bool { didSet { updateFont() } }
    override var titleText: String { didSet { metricsChanged() } }
    override var icon: String? { didSet { metricsChanged() } }
    override var iconSizeOverride: CGFloat? { didSet { metricsChanged() } }
    override var contentFontOverride: NSFont? { didSet { metricsChanged() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        usesMeasuredContent = true; usesGrayscaleText = true
        updateFont()
    }
    required init?(coder: NSCoder) { nil }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
    override var intrinsicContentSize: NSSize { paddedContentSize }
    private func updateFont() {
        let size: CGFloat = sm ? 12 : 13
        let base = NSFont(name: "Arial", size: size) ?? .systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Medium", size: size)]])
        contentFontOverride = NSFont(descriptor: descriptor, size: size) ?? base
    }
    private func metricsChanged() {
        invalidateIntrinsicContentSize(); needsDisplay = true
        onMetricsChange?()
    }
}

private final class ModalTitleTextField: NSTextField {
    override func draw(_ dirtyRect:NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = alignmentRect(forFrame:bounds)
        guard rect.width > 0 else { return }
        let text = NSMutableAttributedString(attributedString:attributedStringValue)
        text.addAttribute(.foregroundColor,value:textColor ?? Theme.text.color,range:NSRange(location:0,length:text.length))
        var line = CTLineCreateWithAttributedString(text),ascent:CGFloat = 0
        let width = CTLineGetTypographicBounds(line,&ascent,nil,nil)
        if width > Double(rect.width) {
            let token = NSAttributedString(string:"…",attributes:[.font:font ?? NSFont.systemFont(ofSize:15.5,weight:.bold),
                .foregroundColor:textColor ?? Theme.text.color])
            line = CTLineCreateTruncatedLine(line,Double(rect.width),.end,CTLineCreateWithAttributedString(token)) ?? line
        }
        context.saveGState();context.clip(to:bounds)
        context.setShouldSmoothFonts(false);context.textMatrix = .identity
        if isFlipped {
            context.translateBy(x:0,y:bounds.minY+bounds.maxY);context.scaleBy(x:1,y:-1)
        }
        // CSS rounds ascent/descent separately for normal line boxes. AppKit's
        // cell rounds descent upward instead, shifting the Latin baseline.
        let top = isFlipped ? bounds.minY+bounds.maxY-rect.minY : rect.maxY
        context.textPosition = NSPoint(x:rect.minX,y:top-ascent.rounded())
        CTLineDraw(line,context);context.restoreGState()
    }
}

/// CSS h3 keeps the system Latin face but uses public PingFang for Chinese.
/// Its15.5pt normal line box is18pt for Latin and21pt with the CJK fallback.
func makeModalTitleLabel(_ title:String) -> NSTextField {
    let label = ModalTitleTextField(labelWithString:title)
    let font = NSFont.systemFont(ofSize:15.5,weight:.bold)
    label.font = font
    label.attributedStringValue = vSystemText(title,font:font,
        fallbackFont:NSFont(name:"PingFangSC-Semibold",size:15.5) ?? font,
        breakMode:.byTruncatingTail)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.hbText = "text"
    label.setAccessibilityIdentifier("modal-title")
    return label
}

/// Parent resizing must constrain custom sheets too. Use a width-dependent
/// natural height so wrapping is measured before applying the 86% ceiling.
class ModalWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private weak var sizingParent: NSWindow?
    private var preferredWidth: CGFloat = ModalLayout.width
    private var contentHeight: ((CGFloat) -> CGFloat)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        // Editing notifications can run before AppKit has reassigned its
        // shared field editor. Paint the committed owner before the next frame.
        if accepted { ModalFieldBox.refreshFocus(in:self) }
        return accepted
    }

    // Borderless sheets do not get the titled-window keyboard handling. Route
    // editing to this sheet's native editor before application/session menus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if attachedSheet == nil, modifiers == .command, let editor = firstResponder as? NSTextView {
            let selectors: [String: Selector] = ["a": #selector(NSText.selectAll(_:)),
                "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)),
                "v": #selector(NSText.paste(_:))]
            if let action = selectors[event.charactersIgnoringModifiers?.lowercased() ?? ""],
               editor.tryToPerform(action, with: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        KeyboardFocusVisibility.observe(event, in: self)
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.type == .keyDown, modifiers == .command,
           ["a", "c", "x", "v"].contains(event.charactersIgnoringModifiers?.lowercased() ?? ""),
           performKeyEquivalent(with: event) { return }
        if attachedSheet == nil, event.type == .keyDown, event.keyCode == 48,
           modifiers.isEmpty || modifiers == .shift {
            // Recalculate after dynamic fields have been hidden/reparented.
            // NSTextView keeps Option-Tab available for literal indentation.
            if moveFormFocus(backwards: modifiers == .shift) { return }
        }
        super.sendEvent(event)
    }

    private func moveFormFocus(backwards: Bool) -> Bool {
        guard let contentView else { return false }
        contentView.layoutSubtreeIfNeeded()
        func inputs(_ view: NSView) -> [NSView] {
            guard !view.isHiddenOrHasHiddenAncestor else { return [] }
            if let control = view as? NSControl {
                guard control.isEnabled else { return [] }
                // Wrapping labels can be selectable while refusing first responder.
                // Including them makes Tab abandon the editor for the window.
                if let field = control as? NSTextField {
                    return field.acceptsFirstResponder && (field.isEditable || field.isSelectable) ? [field] : []
                }
                if control.acceptsFirstResponder { return [control] }
            }
            if let editor = view as? NSTextView {
                return !editor.isFieldEditor && (editor.isEditable || editor.isSelectable) ? [editor] : []
            }
            return view.subviews.flatMap(inputs)
        }
        // Window coordinates always increase upwards, including flipped stacks.
        let ordered = inputs(contentView).sorted {
            let a = $0.convert($0.bounds, to: nil), b = $1.convert($1.bounds, to: nil)
            if abs(a.midY-b.midY) > 8 { return a.midY > b.midY }
            return a.minX < b.minX
        }
        guard !ordered.isEmpty else { return false }
        let current = ordered.firstIndex { view in
            view === firstResponder || (view as? NSControl)?.currentEditor() === firstResponder
        }
        let step = backwards ? -1 : 1
        let index = current.map { ($0 + step + ordered.count) % ordered.count }
            ?? (backwards ? ordered.count-1 : 0)
        let next = ordered[index]
        guard makeFirstResponder(next) else { return false }
        next.scrollToVisible(next.bounds)
        return true
    }

    /// Present the completed surface and its contents together. Hiding only the
    /// content layer leaves AppKit's window backing visible as a blank sheet.
    func present(in parent: NSWindow?, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        guard !isVisible, sheetParent == nil else { return }
        KeyboardFocusVisibility.install()
        animationBehavior = .none
        let focus = initialFirstResponder
        refit()
        contentView?.layoutSubtreeIfNeeded()
        autorecalculatesKeyViewLoop = true
        recalculateKeyViewLoop()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let contentView {
            contentView.layer?.removeAnimation(forKey: "harbor-modal-entry")
            contentView.layer?.opacity = 1
            contentView.layer?.transform = CATransform3DIdentity
            contentView.displayIfNeeded()
        }
        CATransaction.commit()
        if let parent {
            parent.beginSheet(self, completionHandler:completionHandler)
            makeKey()
        } else {
            center()
            makeKeyAndOrderFront(nil)
        }
        makeFirstResponder(focus ?? contentView)
    }

    func fitToParent(_ parent: NSWindow?, preferredWidth: CGFloat = ModalLayout.width,
                     contentHeight: @escaping (CGFloat) -> CGFloat) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: sizingParent)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: sizingParent)
        sizingParent = parent; self.preferredWidth = preferredWidth; self.contentHeight = contentHeight
        if let parent {
            for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(refit), name: name, object: parent)
            }
        }
        refit()
    }
    @objc func refit() {
        guard let contentHeight else { return }
        // Width-dependent forms temporarily reparent their retained inputs.
        // AppKit clears initialFirstResponder when its view is detached.
        let initialFocus = initialFirstResponder as? NSView
        defer {
            if !isVisible, let initialFocus, initialFocus.window === self {
                initialFirstResponder = initialFocus
            }
        }
        let screenSize = (sizingParent?.screen ?? screen ?? NSScreen.main)?.visibleFrame.size
            ?? NSSize(width: 1400, height: 900)
        let parentSize = sizingParent?.contentView?.bounds.size ?? screenSize
        let available = NSSize(width: min(parentSize.width, screenSize.width),
                               height: min(parentSize.height, screenSize.height))
        let width = min(preferredWidth, floor(available.width * (preferredWidth >= 640 ? 0.94 : 0.92)))
        let size = ModalLayout.size(preferred: NSSize(width: preferredWidth, height: contentHeight(width)), available: available)
        if contentView?.frame.size != size { setContentSize(size) }
    }
}

private final class ModalCloseCell:NSButtonCell {
    override func imageRect(forBounds bounds:NSRect)->NSRect {
        // Arial16's18px inline line box and SVG vertical-align:-2 place
        // the13px art7px below the top, inside the4px vertical padding.
        NSRect(x:bounds.midX-6.5,y:controlView?.isFlipped == true ? bounds.minY+7:bounds.maxY-20,width:13,height:13)
    }
}

final class ModalCloseButton: FocusVisibleButton {
    private var hovered = false
    private lazy var colorMotion:ControlColorMotion = {
        let motion=ControlColorMotion(in:self,duration:0.16)
        motion.onUpdate={ [weak self] in self?.applyColors() }
        return motion
    }()
    var displayedColors:[NSColor] { colorMotion.colors }
    init(target: AnyObject?, action: Selector?) {
        super.init(frame: NSRect(origin: .zero, size: ModalLayout.closeSize))
        let measured=ModalCloseCell(textCell:"")
        if let previous=cell as? NSButtonCell {
            measured.bezelStyle=previous.bezelStyle;measured.highlightsBy=previous.highlightsBy
            measured.showsStateBy=previous.showsStateBy;measured.imageScaling=previous.imageScaling
        }
        cell=measured
        self.target = target; self.action = action
        title = ""; isBordered = false; imagePosition = .imageOnly
        image = hbIcon("x", size: 13, tint: Theme.dyn("text3"))
        keyEquivalent = "\u{1b}"; keyEquivalentModifierMask = []
        setAccessibilityIdentifier("modal-close"); setAccessibilityLabel(L("关闭"))
        wantsLayer = true; layer?.cornerRadius = 6
        layer?.hbBgResolver = { [weak self] in self?.restyle();return self?.layer?.backgroundColor }
        restyle()
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { ModalLayout.closeSize }
    override var isEnabled:Bool { didSet { if !isEnabled { hovered=false };restyle() } }
    override func mouseEntered(with event: NSEvent) {
        guard isEnabled,!isHiddenOrHasHiddenAncestor else { return }
        hovered = true; restyle(animated:true)
    }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle(animated:true) }
    override func viewDidHide() { super.viewDidHide();hovered=false;restyle() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();hovered=false;restyle() }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { hovered=false;restyle() }
        super.viewWillMove(toSuperview:newSuperview)
    }
    private func restyle(animated:Bool=false) {
        let active=hovered && isEnabled
        colorMotion.set([active ? Theme.btn.color : NSColor.clear,
                         Theme.c(active ? "text":"text3").color],animated:animated)
        applyColors()
    }
    private func applyColors() {
        let colors=displayedColors
        guard colors.count==2 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = colors[0].alphaComponent > 0 ? colors[0].cgColor : nil
        // The non-template vector draws its own foreground. Native tint alone
        // cannot update it, and color frames must use the same interpolation.
        image=hbIcon("x",size:13,tint:colors[1])
        CATransaction.commit()
    }
}
