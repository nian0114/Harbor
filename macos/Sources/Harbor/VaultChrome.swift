import AppKit
import CoreText
import HarborKit

/// 原型 Vault 页共享构件：.toolbar / .field / .btn-split / .table 卡片 /
/// .pill / .icon-btn / .switch.green / .hintbox / .empty / .section-title。
/// 浅色数值逐条取自 prototype/styles.css；深色走 Theme 同名 token。

final class VFlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

final class VPanel: NSStackView {
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 10
        // CSS padding18 begins inside the one-point border. Stack insets
        // and child width constraints both describe that same content box.
        edgeInsets = NSEdgeInsets(top: 19, left: 19, bottom: 19, right: 19)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.hbBg = "card"
        layer?.borderWidth = 1
        layer?.hbBorder = "cardBorder"
        layer?.masksToBounds = false
        vApplySurfaceShadow(self)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        vUpdateSurfaceShadow(self, radius: 12)
    }

    func append(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        if view.accessibilityIdentifier() == "panel-subtitle", let heading = arrangedSubviews.last as? VPanelHeading {
            // h4 margin-bottom 12 plus p-sub margin-top -8.
            setCustomSpacing(4, after: heading)
        }
        addArrangedSubview(view)
        if view is VPanelHeading { setCustomSpacing(12, after: view) }
        if view.accessibilityIdentifier() == "panel-subtitle" { setCustomSpacing(12, after: view) }
        view.widthAnchor.constraint(equalTo: widthAnchor, constant: -38).isActive = true
    }
}

final class VPanelColumns: NSStackView {
    override var isFlipped: Bool { true }
    private var stackedWidth: NSLayoutConstraint!
    private var rowHeight: NSLayoutConstraint?
    private var stacked = true
    private var viewportObserver: NSObjectProtocol?

    init(left: NSView, right: NSView, equalHeightInRow: Bool = false) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 14
        for panel in [left, right] {
            panel.translatesAutoresizingMaskIntoConstraints = false
            addArrangedSubview(panel)
            setVisibilityPriority(.mustHold, for: panel)
        }
        // The stack supplies the width on its main axis in horizontal mode.
        stackedWidth = left.widthAnchor.constraint(equalTo: widthAnchor)
        if equalHeightInRow {
            rowHeight = left.heightAnchor.constraint(equalTo: right.heightAnchor)
        }
        NSLayoutConstraint.activate([
            stackedWidth, left.widthAnchor.constraint(equalTo: right.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = viewportObserver { NotificationCenter.default.removeObserver(observer) }
        viewportObserver = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
                object: window, queue: .main) { [weak self] _ in self?.needsLayout = true }
        }
        needsLayout = true
    }

    deinit {
        if let observer = viewportObserver { NotificationCenter.default.removeObserver(observer) }
    }

    override func layout() {
        let shouldStack = DesktopViewport.isCompact(self)
        if shouldStack != stacked {
            stackedWidth.isActive = false
            rowHeight?.isActive = false
            orientation = shouldStack ? .vertical : .horizontal
            alignment = shouldStack ? .centerX : .top
            distribution = shouldStack ? .fill : .fillEqually
            stackedWidth.isActive = shouldStack
            rowHeight?.isActive = !shouldStack
            stacked = shouldStack
        }
        super.layout()
    }
}

func vPanelTitle(_ title: String, icon: String) -> NSView {
    VPanelHeading(title, icon: icon)
}

// ---------- .field 搜索框 ----------
final class VField: ModalFieldBox, NSTextFieldDelegate {
    let entry = NSTextField()
    var onChange: (() -> Void)?
    var onCancel: (() -> Void)?
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), let onCancel else { return false }
        onCancel(); return true
    }
    init(placeholder: String, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: VaultToolbarLayout.fieldHeight))
        entry.autoresizingMask = [.width]
        entry.isBordered = false
        entry.drawsBackground = false
        entry.focusRingType = .none
        entry.lineBreakMode = .byTruncatingTail
        entry.font = .systemFont(ofSize: 13)
        entry.hbText = "text"
        entry.placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: Theme.dyn("text3")])
        entry.delegate = self
        addSubview(entry)
        layoutSingleLineField(entry, in: bounds.insetBy(dx: 12, dy: 0))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        layoutSingleLineField(entry, in: bounds.insetBy(dx: 12, dy: 0))
    }
    var stringValue: String {
        get { entry.stringValue }
        set { entry.stringValue = newValue }
    }
    func controlTextDidChange(_ obj: Notification) { onChange?() }
}

// ---------- .btn-split + 下拉 .menu ----------
struct VMenuEntry {
    let title: String
    var red = false
    var enabled = true
    var sep = false
    var icon: String?
    var image: NSImage?
    var shortcut: String?
    var checked = false
    var badge: String?
    var header = false
    var validate: (() -> Bool)?
    var fire: (() -> Void)?
    init(_ title: String, red: Bool = false, enabled: Bool = true,
         icon: String? = nil, shortcut: String? = nil, checked: Bool = false,
         badge: String? = nil, header: Bool = false,
         fire: (() -> Void)? = nil) {
        self.icon = icon; self.shortcut = shortcut; self.checked = checked
        self.badge = badge; self.header = header
        self.title = title; self.red = red
        self.enabled = enabled; self.fire = fire
    }
    init(_ title: String, red: Bool = false, enabled: Bool = true,
         icon: String? = nil, shortcut: String? = nil, checked: Bool = false,
         badge: String? = nil, header: Bool = false, validate: @escaping () -> Bool,
         fire: (() -> Void)? = nil) {
        self.init(title,red:red,enabled:enabled,icon:icon,shortcut:shortcut,checked:checked,badge:badge,header:header,fire:fire)
        self.validate = validate
    }
    static var separator: VMenuEntry {
        var e = VMenuEntry(""); e.sep = true; e.enabled = false
        return e
    }
}


/// HTML buttons use Arial and its public CJK fallback. Measure both halves
/// from that same shaped content instead of reserving a fixed arrow width.
enum SplitButtonMetrics {
    static let font = HTMLButtonTypography.normalFont
    static func configure(_ button: HBtn) {
        button.contentFontOverride = font
        button.usesMeasuredContent = true
    }
    /// Includes the one-point seam; the arrow's content owns only its padding.
    static func dropdownWidth(_ button: HBtn) -> CGFloat {
        ceil((button.measuredTextSize.width + 16) * 64) / 64 + 1
    }
}

final class VSplit: NSView {
    let main = HBtn("")
    let dd = HBtn("▾")
    var entries: [VMenuEntry] = []
    init(_ title: String, icon: String? = nil) {
        super.init(frame: .zero)
        main.titleText = title
        main.icon = icon
        SplitButtonMetrics.configure(main)
        SplitButtonMetrics.configure(dd)
        main.layer?.maskedCorners = [.layerMinXMinYCorner,
                                     .layerMinXMaxYCorner]
        dd.layer?.maskedCorners = [.layerMaxXMinYCorner,
                                   .layerMaxXMaxYCorner]
        dd.onTap = { [weak self] in
            guard let self else { return }
            VMenu.show(anchor: self.dd, entries: self.entries)
        }
        addSubview(main)
        addSubview(dd)
        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.hbBg = "lineStrong"
        addSubview(sep)
        self.sep = sep
    }
    required init?(coder: NSCoder) { fatalError() }
    private weak var sep: NSView?
    func size() {
        let mw = main.paddedContentSize.width
        let dw = SplitButtonMetrics.dropdownWidth(dd)
        let height = max(main.paddedContentSize.height, dd.paddedContentSize.height)
        main.frame = NSRect(x: 0, y: 0, width: mw, height: height)
        sep?.frame = NSRect(x: mw, y: 0, width: 1, height: height)
        dd.frame = NSRect(x: mw + 1, y: 0, width: dw - 1, height: height)
        frame.size = NSSize(width: mw + dw, height: height)
    }
}

// ---------- .table 卡片 ----------
final class VCard: VCardSurface {
    let box = VFlippedStack()
    override init(frame f: NSRect) {
        super.init(frame: f)
        box.orientation = .vertical
        box.spacing = 0
        box.alignment = .leading
        box.translatesAutoresizingMaskIntoConstraints = false
        contentSurface.addSubview(box)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: contentSurface.topAnchor),
            box.leadingAnchor.constraint(equalTo: contentSurface.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: contentSurface.trailingAnchor),
            box.bottomAnchor.constraint(equalTo: contentSurface.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func fill(header: NSView, rows: [NSView]) {
        box.arrangedSubviews.forEach {
            box.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        header.translatesAutoresizingMaskIntoConstraints = false
        box.addArrangedSubview(header)
        header.widthAnchor.constraint(
            equalTo: box.widthAnchor).isActive = true
        for (i, r) in rows.enumerated() {
            if let vr = r as? VRow { vr.isLast = i == rows.count - 1 }
            r.translatesAutoresizingMaskIntoConstraints = false
            box.addArrangedSubview(r)
            r.widthAnchor.constraint(
                equalTo: box.widthAnchor).isActive = true
        }
    }
}

/// .table th：12px semibold text2，bg tableHead，padding 11x14，底线。
func vHead(_ cols: [(String, CGFloat)]) -> NSView {
    vHeadViews(cols.map { (vLabel($0.0, head: true), $0.1) })
}
func vHeadViews(_ cols: [(NSView, CGFloat)]) -> NSView {
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 28
    row.edgeInsets = NSEdgeInsets(top: 11, left: 14,
                                  bottom: 11, right: 14)
    row.wantsLayer = true
    row.layer?.hbBg = "tableHead"
    for (v, w) in cols {
        v.translatesAutoresizingMaskIntoConstraints = false
        if w > 0 {
            v.widthAnchor.constraint(equalToConstant: w).isActive = true
        } else {
            v.widthAnchor.constraint(
                greaterThanOrEqualToConstant: 110).isActive = true
            v.setContentHuggingPriority(.init(1), for: .horizontal)
        }
        row.addArrangedSubview(v)
    }
    let line = NSView()
    line.wantsLayer = true
    line.layer?.hbBg = "line"
    line.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(line)
    NSLayoutConstraint.activate([
        line.leadingAnchor.constraint(equalTo: row.leadingAnchor),
        line.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        line.heightAnchor.constraint(equalToConstant: 1),
        row.heightAnchor.constraint(equalToConstant: 37),
    ])
    return row
}

/// .table td 行：padding 11x14，13px，底分隔线（末行无）。
class VRow: NSStackView {
    var isLast = false { didSet { needsDisplay = true } }
    override init(frame f: NSRect) {
        super.init(frame: f)
        orientation = .horizontal
        spacing = 28
        edgeInsets = NSEdgeInsets(top: 11, left: 14,
                                  bottom: 11, right: 14)
        heightAnchor.constraint(
            greaterThanOrEqualToConstant: 40).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        guard !isLast else { return }
        Theme.rowLine.color.setFill()
        NSRect(x: 0, y: bounds.height - 1,
               width: bounds.width, height: 1).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

func vEmptyRow(_ text: String) -> NSView {
    let r = VRow()
    let l = vLabel(text, dim: true)
    l.font = .systemFont(ofSize: 13)
    l.alignment = .center
    r.edgeInsets = NSEdgeInsets(top: 26, left: 14, bottom: 26, right: 14)
    l.translatesAutoresizingMaskIntoConstraints = false
    r.addArrangedSubview(l)
    l.widthAnchor.constraint(
        equalTo: r.widthAnchor, constant: -28).isActive = true
    r.isLast = true
    return r
}

// ---------- 标签 / pill / icon-btn / switch ----------
func vLabel(_ s: String, mono: Bool = false, bold: Bool = false,
            dim: Bool = false, head: Bool = false) -> NSTextField {
    let l = InheritingTextField(labelWithString: s)
    if head {
        l.font = .systemFont(ofSize: 12, weight: .semibold)
        l.hbText = "text2"
    } else if mono {
        l.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        l.hbText = dim ? "text2" : "inherit"
    } else {
        l.font = .systemFont(ofSize: 13,
                             weight: bold ? .semibold : .regular)
        l.hbText = dim ? "text3" : "inherit"
    }
    l.lineBreakMode = .byTruncatingTail
    return l
}

/// .pill：dot + 11.5 semibold，radius 20，padding 3x9。
final class VPill: ScopedToolTipView {
    enum Kind { case on, off, err, run, wait }
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private let hasDot: Bool
    private var lineBoxHeight: CGFloat = 0
    private static func colors(_ kind: Kind) -> (String, String) {
        switch kind {
        case .on: return ("greenPillBg", "greenPillFg")
        case .off: return ("surface3", "text3")
        case .err: return ("dangerBg", "pillErrFg")
        case .run: return ("pillRunBg", "pillRunFg")
        case .wait: return ("pillWaitBg", "pillWaitFg")
        }
    }
    init(_ text: String, kind: Kind, dot hasDot: Bool = true) {
        self.hasDot = hasDot
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        let (bg, fg) = Self.colors(kind)
        layer?.hbBg = bg
        label.stringValue = text
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.hbText = fg
        if hasDot {
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3
            dot.layer?.hbBg = fg
            addSubview(dot)
        }
        addSubview(label)
        measureLineBox()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        let size = label.intrinsicContentSize
        return NSSize(width: ceil(size.width) + (hasDot ? 29 : 18),
                      height: max(hasDot ? 6 : 0, lineBoxHeight) + 6)
    }
    private func measureLineBox() {
        let font = label.font ?? .systemFont(ofSize: 11.5, weight: .semibold)
        let line = CTLineCreateWithAttributedString(label.attributedStringValue)
        var height = font.ascender.rounded() + (-font.descender).rounded()
        // The abstract system font reports SF's compact metrics even for its
        // PingFang fallback. Use each shaped run's actual Windows line metrics,
        // rounding ascent/descent separately as the browser's normal line box
        // does. This preserves 13pt Latin and 16pt CJK boxes at 11.5pt.
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName] else { continue }
            let runFont = value as! CTFont
            guard let table = CTFontCopyTable(runFont, CTFontTableTag(kCTFontTableOS2), []) else { continue }
            let bytes = table as Data
            let units = CGFloat(CTFontGetUnitsPerEm(runFont))
            guard bytes.count >= 78, units > 0 else { continue }
            func metric(_ offset: Int) -> CGFloat {
                CGFloat(Int(bytes[offset]) << 8 | Int(bytes[offset + 1])) * CTFontGetSize(runFont) / units
            }
            height = max(height, metric(74).rounded() + metric(76).rounded())
        }
        lineBoxHeight = height
        invalidateIntrinsicContentSize(); needsLayout = true
    }
    override func layout() {
        super.layout()
        layer?.cornerRadius = min(20, bounds.height / 2)
        if hasDot { dot.frame = NSRect(x: 9, y: bounds.midY - 3, width: 6, height: 6) }
        let x: CGFloat = hasDot ? 20 : 9
        layoutSingleLineField(label, in: NSRect(x: x, y: 3,
            width: max(0, bounds.width - x - 9), height: max(0, bounds.height - 6)))
    }
    func setText(_ t: String, kind: Kind) {
        label.stringValue = t
        measureLineBox()
        let (bg, fg) = Self.colors(kind)
        layer?.hbBg = bg
        label.hbText = fg
        dot.layer?.hbBg = fg
    }
}

/// .icon-btn：26x26 radius 6；del hover 红底红字；bm on 琥珀。
final class VIconBtn: FocusVisibleButton {
    enum Kind { case plain, del, bm }
    enum Role { case content, table, snippet, knownCard }
    private let kind: Kind
    private let icon: String
    private let iconRole: Role
    var bmOn = false { didSet { restyle() } }
    var showsCopySuccess = false { didSet { restyle() } }
    private var hovered = false
    init(icon: String, kind: Kind = .plain, role: Role = .content) {
        self.kind = kind; self.icon = icon; self.iconRole = role
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyle()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyle()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }
    private func restyle() {
        let idleToken = iconRole == .snippet ? "titlebarText" : iconRole == .knownCard ? "text3" : "text2"
        let tint: NSColor
        switch kind {
        case .plain: tint = Theme.dyn(idleToken)
        case .del: tint = hovered ? Theme.dyn("pillErrFg")
            : Theme.dyn(idleToken)
        case .bm: tint = bmOn ? Theme.dyn("amber") : Theme.dyn("text3")
        }
        image = hbIcon(showsCopySuccess ? "check" : icon, size: iconRole == .content ? 15 : 13,
                       tint: showsCopySuccess ? Theme.dyn("green") : tint)
        imagePosition = .imageOnly
        layer?.hbBgResolver = { [weak self] in
            guard let self, self.hovered else { return nil }
            switch self.kind {
            case .del: return Theme.dangerBg.color.cgColor
            default: return self.iconRole == .snippet
                ? NSColor.white.withAlphaComponent(0.08).cgColor : Theme.btn.color.cgColor
            }
        }
    }
}

/// Shared desktop switch. Legacy 22pt layout envelopes center a 20pt track.
class VSwitch: ScopedToolTipControl, KeyboardFocusAppearance {
    private var suppressAction = false
    private var tracking: NSTrackingArea?
    private(set) var hovered = false, pressed = false
    private var mouseArmed = false
    private var focusVisible = false
    override var isEnabled: Bool { didSet { if !isEnabled { mouseArmed = false; pressed = false }; place(animated:false) } }
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            place(animated: true)
            if !suppressAction { sendAction(action, to: target) }
        }
    }
    private var motion: SwitchMotion!
    override init(frame f: NSRect) {
        super.init(frame: NSRect(x: f.origin.x, y: f.origin.y,
                                 width: 38, height: 22))
        wantsLayer = true
        motion = SwitchMotion(in: self)
        setAccessibilityElement(true); setAccessibilityRole(.checkBox)
        place(animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Restore persisted state after a rejected change without another action.
    func setOn(_ on: Bool, notify: Bool = false) {
        let previous = suppressAction
        suppressAction = !notify
        defer { suppressAction = previous }
        isOn = on
    }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func mouseDown(with e: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        focusVisible = false
        mouseArmed = true; pressed = true; place(animated:true)
    }
    override func mouseDragged(with event: NSEvent) {
        guard mouseArmed else { return }
        pressed = bounds.contains(convert(event.locationInWindow,from:nil)); place(animated:true)
    }
    override func mouseUp(with event: NSEvent) {
        let commit = mouseArmed && isEnabled && bounds.contains(convert(event.locationInWindow,from:nil))
        mouseArmed = false; pressed = false
        if commit { activate() } else { place(animated:true) }
    }
    override func keyDown(with event: NSEvent) {
        KeyboardFocusVisibility.observe(event, in: window)
        guard isEnabled else { return }
        if event.keyCode == 49 { focusVisible = true; if !event.isARepeat { activate() }; place(animated:true) }
        else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        activate()
        return true
    }
    func activate() { guard isEnabled else { return }; isOn.toggle() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event:NSEvent) { hovered = true; place(animated:true) }
    override func mouseExited(with event:NSEvent) { hovered = false; place(animated:true) }
    override func becomeFirstResponder() -> Bool { let result = super.becomeFirstResponder(); focusVisible = result; place(animated:false); return result }
    override func resignFirstResponder() -> Bool { let result = super.resignFirstResponder(); focusVisible = false; place(animated:false); return result }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
    override func accessibilityValue() -> Any? { isOn ? 1 : 0 }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        place(animated: false)
    }
    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 22) }
    override func layout() { super.layout(); motion?.layout() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); mouseArmed = false; pressed = false; motion?.windowChanged() }
    override func viewDidHide() { super.viewDidHide(); mouseArmed = false; pressed = false; hovered = false; place(animated:false) }
    override func viewDidUnhide() { super.viewDidUnhide(); place(animated: false) }
    func refreshKeyboardFocusAppearance() { place(animated: false) }
    private func place(animated: Bool) {
        motion?.update(on: isOn, hovered: hovered, pressed: pressed, enabled: isEnabled,
                       focused: focusVisible && KeyboardFocusVisibility.isVisible(in: window) && window?.firstResponder === self, animated: animated)
    }
}

// ---------- hintbox / codebox / HModal ----------
enum VHintStyle { case blue, amber, red }

func vHintBox(_ text: String, style: VHintStyle = .blue) -> NSView {
    let v = VTextBox()
    v.wantsLayer = true
    v.layer?.cornerRadius = 9
    v.layer?.borderWidth = 1
    let bg: String, bd: String, fg: String
    switch style {
    case .blue:  bg = "hintBlueBg";  bd = "hintBlueLine";  fg = "hintBlueFg"
    case .amber: bg = "hintAmberBg"; bd = "hintAmberLine"; fg = "hintAmberFg"
    case .red:   bg = "errBg";       bd = "errLine";       fg = "hintRedFg"
    }
    v.layer?.hbBg = bg
    v.layer?.hbBorder = bd
    let l = HintBoxLabel(wrappingLabelWithString: "")
    l.usesGrayscaleText = true
    l.font = .systemFont(ofSize: 12)
    l.lineBreakMode = .byWordWrapping; l.maximumNumberOfLines = 0
    l.stringValue = text; l.hbText = fg
    l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    l.translatesAutoresizingMaskIntoConstraints = false
    l.setContentCompressionResistancePriority(.required, for: .vertical)
    v.setContentCompressionResistancePriority(.required, for: .vertical)
    v.addSubview(l)
    NSLayoutConstraint.activate([
        l.topAnchor.constraint(equalTo: v.topAnchor, constant: 10),
        l.leadingAnchor.constraint(equalTo: v.leadingAnchor,
                                   constant: 13),
        l.trailingAnchor.constraint(equalTo: v.trailingAnchor,
                                    constant: -13),
        l.bottomAnchor.constraint(equalTo: v.bottomAnchor,
                                  constant: -10),
    ])
    return v
}

/// 原型 .codebox：#f4f6f8 底、1px line 边框、圆角 9、等宽文本 + 可选右侧附件（tag / 复制按钮）。
func vCodeBox(_ text: String, trailing: NSView? = nil) -> NSView {
    let v = VTextBox()
    v.wantsLayer = true
    v.layer?.cornerRadius = 9
    v.layer?.borderWidth = 1
    v.layer?.hbBg = "subtle"
    v.layer?.hbBorder = "line"
    v.isCode = true
    // Match the CSS public font fallback. AppKit's system UI monospace has
    // a wider advance and breaks a long fingerprint earlier than the browser.
    let l = vWrappedLabel(text, font: vCodeFont(), token: "text", breakMode: .byCharWrapping)
    l.usesGrayscaleText = true
    l.isSelectable = true
    l.translatesAutoresizingMaskIntoConstraints = false
    v.addSubview(l)
    if let tr = trailing {
        tr.translatesAutoresizingMaskIntoConstraints = false
        tr.setContentHuggingPriority(.required, for: .horizontal)
        tr.setContentCompressionResistancePriority(.required, for: .horizontal)
        v.addSubview(tr)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14),
            l.topAnchor.constraint(greaterThanOrEqualTo: v.topAnchor, constant: 11),
            l.bottomAnchor.constraint(lessThanOrEqualTo: v.bottomAnchor, constant: -11),
            l.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            l.trailingAnchor.constraint(equalTo: tr.leadingAnchor, constant: -8),
            tr.topAnchor.constraint(greaterThanOrEqualTo: v.topAnchor, constant: 11),
            tr.bottomAnchor.constraint(lessThanOrEqualTo: v.bottomAnchor, constant: -11),
            tr.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            tr.centerYAnchor.constraint(equalTo: v.centerYAnchor),
        ])
    } else {
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14),
            l.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            l.topAnchor.constraint(equalTo: v.topAnchor, constant: 11),
            l.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -11),
        ])
    }
    return v
}

/// 原型 .modal：圆角14、语义1px边框与head/body/foot内容盒。
private final class HModalWindow: ModalWindow {}

final class HModal: NSView {
    override var acceptsFirstResponder: Bool { true }
    let body = VFlippedStack()
    let foot = NSStackView()
    let headRow = NSStackView()
    private let bodyScroll = NSScrollView()
    private let modalW: CGFloat
    private weak var sheetWin: HModalWindow?
    private weak var parentWin: NSWindow?
    private var onDismiss: ((Bool) -> Void)?
    private var dismissed = false
    private var footerHeightConstraint: NSLayoutConstraint!
    private var footerButtons: [(button: ModalFooterButton, width: NSLayoutConstraint)] = []
    /// Recovery secrets must be acknowledged before the sheet can be discarded.
    var permitsDismissal: ((Bool) -> Bool)?

    init(title: String, icon: String? = nil, iconTint: NSColor? = nil, iconSize: CGFloat = 17,
         width: CGFloat = ModalLayout.width, pill: NSView? = nil) {
        self.modalW = width
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 200))
        hbForegroundScope = "text"
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.hbBg = "card"
        layer?.borderWidth = ModalLayout.borderWidth; layer?.hbBorder = "overlayBorder"

        // .modal-head
        headRow.orientation = .horizontal
        headRow.spacing = 8
        headRow.alignment = .centerY
        headRow.translatesAutoresizingMaskIntoConstraints = false
        if let icon {
            let iv = NSImageView(image: hbIcon(
                icon, size: iconSize, tint: iconTint ?? Theme.dyn("text")))
            iv.setContentHuggingPriority(.required, for: .horizontal)
            headRow.addArrangedSubview(iv)
        }
        let tl = makeModalTitleLabel(title)
        // A host name must yield to the fixed sheet width and its actions.
        // Otherwise AppKit treats the title's intrinsic width as a window minimum.
        tl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headRow.addArrangedSubview(tl)
        if let pill { headRow.addArrangedSubview(pill) }
        headRow.addArrangedSubview(NSView())
        let xb = ModalCloseButton(target: self, action: #selector(hitCancel))
        xb.translatesAutoresizingMaskIntoConstraints = false
        xb.widthAnchor.constraint(equalToConstant: ModalLayout.closeSize.width).isActive = true
        xb.heightAnchor.constraint(equalToConstant: ModalLayout.closeSize.height).isActive = true
        headRow.addArrangedSubview(xb)
        addSubview(headRow)

        // .modal-body
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = ModalLayout.bodySpacing
        body.edgeInsets = ModalLayout.bodyInsets
        body.translatesAutoresizingMaskIntoConstraints = false
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false
        bodyScroll.drawsBackground = false
        bodyScroll.hasVerticalScroller = true
        bodyScroll.autohidesScrollers = true
        bodyScroll.scrollerStyle = .overlay
        bodyScroll.documentView = body
        bodyScroll.setAccessibilityIdentifier("modal-body-scroll")
        addSubview(bodyScroll)

        // .modal-foot
        foot.orientation = .horizontal
        foot.spacing = 9
        foot.alignment = .centerY
        foot.translatesAutoresizingMaskIntoConstraints = false
        foot.addArrangedSubview(NSView())
        addSubview(foot)
        footerHeightConstraint = foot.heightAnchor.constraint(equalToConstant: 32)
        let headerLine = NSView(), footerLine = NSView()
        for (line, id) in [(headerLine, "modal-header-line"), (footerLine, "modal-footer-line")] {
            line.wantsLayer = true; line.layer?.hbBg = "line-soft"
            line.setAccessibilityIdentifier(id); line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ModalLayout.borderWidth),
                line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ModalLayout.borderWidth),
                line.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        headerLine.bottomAnchor.constraint(equalTo: bodyScroll.topAnchor).isActive = true
        footerLine.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor).isActive = true

        NSLayoutConstraint.activate([
            headRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ModalLayout.horizontal + ModalLayout.borderWidth),
            headRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ModalLayout.horizontal - ModalLayout.borderWidth),
            headRow.topAnchor.constraint(equalTo: topAnchor, constant: ModalLayout.headerTop + ModalLayout.borderWidth),
            bodyScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ModalLayout.borderWidth),
            bodyScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ModalLayout.borderWidth),
            bodyScroll.topAnchor.constraint(equalTo: headRow.bottomAnchor, constant: ModalLayout.headerBottom + 1),
            body.widthAnchor.constraint(equalTo: bodyScroll.contentView.widthAnchor),
            foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ModalLayout.horizontal + ModalLayout.borderWidth),
            foot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ModalLayout.horizontal - ModalLayout.borderWidth),
            foot.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor, constant: 13),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16 - ModalLayout.borderWidth),
            footerHeightConstraint,
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func moveFooterActionToLeading(_ button: HBtn) {
        foot.removeArrangedSubview(button)
        foot.insertArrangedSubview(button, at: 0)
    }

    func addBody(_ v: NSView, before sibling: NSView? = nil) {
        v.translatesAutoresizingMaskIntoConstraints = false
        if let sibling, let index = body.arrangedSubviews.firstIndex(of:sibling) {
            body.insertArrangedSubview(v, at:index)
        } else {
            body.addArrangedSubview(v)
        }
        v.widthAnchor.constraint(equalTo: body.widthAnchor,
                                 constant: -44).isActive = true
    }

    @discardableResult
    func addFootBtn(_ title: String, style: HBtn.Style = .gray,
                    icon: String? = nil, accept: Bool? = nil,
                    id: String? = nil,
                    onClick: (() -> Void)? = nil) -> HBtn {
        let b = ModalFooterButton(title, style: style, icon: icon)
        if let id { b.setAccessibilityIdentifier(id) }
        b.keyEquivalentModifierMask = []
        if accept == true { b.keyEquivalent = "\r" }
        b.onTap = { [weak self] in
            if let onClick { onClick(); return }
            if let accept { self?.dismiss(accept) }
        }
        attachFootButton(b)
        return b
    }

    /// Attach existing command targets too (ForwardForm), without replacing
    /// their actions or Return binding. CSS stretches mixed-size actions to
    /// the tallest natural line box in the row.
    func attachFootButton(_ button: ModalFooterButton) {
        button.translatesAutoresizingMaskIntoConstraints = false
        foot.addArrangedSubview(button)
        let width = button.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width)
        NSLayoutConstraint.activate([width, button.heightAnchor.constraint(equalTo: foot.heightAnchor)])
        footerButtons.append((button, width))
        button.onMetricsChange = { [weak self] in self?.updateFooterMetrics() }
        updateFooterMetrics()
    }
    private func updateFooterMetrics() {
        for item in footerButtons { item.width.constant = item.button.intrinsicContentSize.width }
        footerHeightConstraint.constant = footerButtons.map { $0.button.intrinsicContentSize.height }.max() ?? 32
        refitToContent()
    }

    override func cancelOperation(_ sender: Any?) { dismiss(false) }
    @objc private func hitCancel() { dismiss(false) }

    /// Reveal validation feedback without placing it below a fixed body clip.
    func refitToContent() {
        guard let sheetWin else { return }
        sheetWin.fitToParent(parentWin, preferredWidth: modalW) { [weak self] width in
            guard let self else { return 140 }
            self.frame.size.width = width
            for _ in 0..<3 { self.layoutSubtreeIfNeeded() }
            return max(140, 2 * ModalLayout.borderWidth + ModalLayout.headerTop + self.headRow.fittingSize.height + ModalLayout.headerBottom + 1 + self.body.fittingSize.height + 13 + self.footerHeightConstraint.constant + 16)
        }
    }

    func dismiss(_ accepted: Bool, afterDismiss: (() -> Void)? = nil) {
        guard !dismissed else { return }
        guard permitsDismissal?(accepted) ?? true else { return }
        ViewEntrance.cancel(in:self)
        dismissed = true
        let sheet = sheetWin
        if let s = sheet {
            // endSheet hides the window without a willClose notification.
            OperationFeedback.dismissAll(in:s)
            DialogRegistry.shared.untrack(s)
            if let p = s.sheetParent ?? parentWin {
                p.endSheet(s)
            } else {
                s.orderOut(nil)
            }
        }
        onDismiss?(accepted)
        onDismiss = nil
        // endSheet's completion can run before AppKit detaches the old sheet.
        // Finish draft/secret cleanup, then wait before opening any successor;
        // otherwise sheetParent(for:) attaches it to a disappearing window.
        if let afterDismiss, let sheet {
            DialogRegistry.afterDismissal(of:sheet,done:afterDismiss)
        }
    }

    func present(kind: String, in window: NSWindow?,
                 done: @escaping (Bool) -> Void) {
        onDismiss = done
        let s = HModalWindow(contentRect: NSRect(x: 0, y: 0, width: modalW, height: 200),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        s.isOpaque = false
        s.backgroundColor = .clear
        s.hasShadow = true
        s.isReleasedWhenClosed = false
        s.contentView = self
        func firstField(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.isEnabled,
               !field.isHiddenOrHasHiddenAncestor { return field }
            return view.subviews.lazy.compactMap { firstField($0) }.first
        }
        s.initialFirstResponder = firstField(self) ?? self
        sheetWin = s
        let w = (window ?? NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first)
            .map { DialogRegistry.sheetParent(for: $0) }
        parentWin = w
        refitToContent()
        DialogRegistry.shared.track(window: s, kind: kind)
        s.present(in:w)
    }
}

func vSectionTitle(_ t: String) -> NSTextField {
    let l = vLabel(t, bold: true)
    l.font = .systemFont(ofSize: 13, weight: .bold)
    return l
}

/// .table 行：底细线 rowLine，无系统选中高亮（原型非 rowlink 无 hover）。
final class VTableRowView: NSTableRowView {
    var hasBottomSeparator = true
    override func drawSeparator(in dirtyRect: NSRect) {
        guard hasBottomSeparator else { return }
        Theme.rowLine.color.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width,
               height: 1).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// Fixed-layout tool tables share the available clip width, including actions.
func vSizeToolColumns(_ columns: [NSTableColumn], width: CGFloat, actionWidth: CGFloat? = nil) {
    guard !columns.isEmpty else { return }
    let action = actionWidth.map { min(max(0, width), $0) } ?? 0
    let count = columns.count - (actionWidth == nil ? 0 : 1)
    let equal = max(0, width-action)/CGFloat(max(1, count))
    for (index, column) in columns.enumerated() {
        let value = index == columns.count-1 && actionWidth != nil ? action : equal
        if abs(column.width-value) > 0.01 { column.width = value }
    }
}

private final class ToolTextCell: NSTextFieldCell {
    var horizontalPadding: CGFloat = 14
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var drawing = super.drawingRect(forBounds: rect.insetBy(dx: min(horizontalPadding, rect.width/2), dy: 0))
        let height = min(drawing.height, TableBodyTypography.size(attributedStringValue).height)
        drawing.origin.y += (drawing.height-height)/2
        drawing.size.height = height
        return drawing
    }
}

final class ToolTextLabel: InheritingTextField {
    private let role: TableBodyTypography.Role
    private var updating = false
    override var stringValue: String { didSet { refresh() } }
    override var lineBreakMode: NSLineBreakMode { didSet { refresh() } }
    init(_ value: String, role: TableBodyTypography.Role, horizontalPadding: CGFloat = 14) {
        self.role = role
        super.init(frame: .zero)
        let cell = ToolTextCell(textCell: value)
        cell.horizontalPadding = horizontalPadding
        cell.isBordered = false; cell.isEditable = false; cell.drawsBackground = false
        self.cell = cell
        isEditable = false; isSelectable = false; isBordered = false; drawsBackground = false
        maximumNumberOfLines = 1; lineBreakMode = .byTruncatingTail
        usesGrayscaleText = true; hbText = "inherit"
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stringValue = value; refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refresh() {
        guard !updating, cell != nil else { return }
        updating = true
        font = TableBodyTypography.font(for: role)
        attributedStringValue = TableBodyTypography.text(stringValue, role: role, breakMode: lineBreakMode)
        toolTip = stringValue
        invalidateIntrinsicContentSize(); needsDisplay = true
        updating = false
    }
    var naturalTextHeight: CGFloat { TableBodyTypography.size(attributedStringValue).height }
}

func vToolLabel(_ text: String, mono: Bool = false, bold: Bool = false) -> NSTextField {
    ToolTextLabel(text, role: mono ? .code : bold ? .bold : .text)
}

/// 圆角白卡片包 NSTableView（共享 TableHeaderView），高度随行数；
/// 0 行时显示居中空态文案。外层再套 scroll 以便与 hintbox 堆叠。
final class VTableCard: VCardSurface {
    let table = NSTableView()
    let scroll = NSScrollView()
    var sizeColumns: ((CGFloat) -> Void)? { didSet { needsLayout = true } }
    private var clipObserver: NSObjectProtocol?
    private var hc: NSLayoutConstraint!
    private var headerHeight: CGFloat = 37
    private var rowCount = 0
    private var emptyTop: NSLayoutConstraint!
    private let emptyL = ToolTextLabel("", role: .text, horizontalPadding: 0)
    override init(frame f: NSRect) {
        super.init(frame: f)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        scroll.layer?.hbBg = "card"
        scroll.translatesAutoresizingMaskIntoConstraints = false
        contentSurface.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: contentSurface.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: contentSurface.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: contentSurface.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: contentSurface.bottomAnchor),
        ])
        // Cells and headers already supply the prototype's own padding.
        // Automatic/full-width styles add AppKit row padding independently of
        // intercellSpacing, shifting the first and last columns a second time.
        table.style = .plain
        table.backgroundColor = Theme.dyn("card")
        table.headerView = TableHeaderView(
            frame: NSRect(x: 0, y: 0, width: 600, height: 37))
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = .zero
        // The prototype's inline action-button strut (29pt), vertical cell
        // padding (22pt), and row separator (1pt) produce 52pt data rows.
        // A 40pt default compressed Keychain/Logs while Known used 52pt.
        table.rowHeight = 52
        table.autoresizingMask = [.width, .height]
        scroll.documentView = table
        scroll.contentView.postsFrameChangedNotifications = true
        clipObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
            object: scroll.contentView, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.sizeColumns?(self.scroll.contentView.bounds.width)
                self.updateGeometry()
            }
        emptyL.hbText = "text3"
        emptyL.alignment = .center
        emptyL.translatesAutoresizingMaskIntoConstraints = false
        contentSurface.addSubview(emptyL)
        emptyTop = emptyL.topAnchor.constraint(equalTo: contentSurface.topAnchor, constant: headerHeight + 26)
        NSLayoutConstraint.activate([
            emptyL.centerXAnchor.constraint(equalTo: contentSurface.centerXAnchor),
            emptyTop,
        ])
        hc = heightAnchor.constraint(equalToConstant: 102)
        hc.isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let clipObserver { NotificationCenter.default.removeObserver(clipObserver) } }
    override func layout() {
        super.layout()
        sizeColumns?(scroll.contentSize.width)
        updateGeometry()
        // A view-based reload can leave NSScrollView at an intermediate
        // document height after the card shrinks, clipping its header outside
        // contentSurface. Retile against the current constrained surface.
        scroll.frame = contentSurface.bounds
        scroll.tile()
        table.tile()
    }
    func setHeaderHeight(_ height: CGFloat) {
        guard headerHeight != height else { return }
        headerHeight = height
        table.headerView?.frame.size.height = height
        emptyTop.constant = height + 26
    }
    func setRows(_ n: Int, emptyText: String) {
        rowCount = n
        emptyL.stringValue = emptyText
        emptyL.isHidden = n != 0
        updateGeometry()
    }
    private func updateGeometry() {
        guard hc != nil else { return }
        setHeaderHeight(TableHeaderTypography.height(for: table))
        let height = headerHeight + (rowCount == 0 ? emptyL.naturalTextHeight + 52 : CGFloat(rowCount)*table.rowHeight)
        if hc.constant != height { hc.constant = height }
    }
}
