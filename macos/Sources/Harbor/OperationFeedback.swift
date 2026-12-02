import AppKit
import QuartzCore
import HarborKit

enum ToastKind: String { case info, ok, err }
private final class ToastLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
private final class ToastBackdrop: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The legacy name is kept for capture selectors. All operation feedback now
/// uses this window-level card; task notifications retain their own channels.
final class SftpToast: NSView {
    enum Phase: String { case pending, visible, exiting, removed }
    static let entryDuration = 0.3
    static let exitDuration = 0.3
    static let removalDelay = 0.35
    private(set) var phase: Phase = .pending
    let ttl: TimeInterval
    let kind: ToastKind
    weak var source: NSView?
    var onRemove: (() -> Void)?
    private let clock: () -> TimeInterval
    private let reduceMotion: () -> Bool
    private var motionObserver: NSObjectProtocol?
    private var startedAt: TimeInterval = 0
    private var exitingAt: TimeInterval = 0
    private var timer: Timer?
    private var onAction: (() -> Void)?
    private var onDismiss: (() -> Void)?
    private var onBody: (() -> Void)?
    private var onStart: ((TimeInterval) -> Void)?
    private let backdrop = ToastBackdrop()
    private let surface = PassView()
    private let icon = PassView()
    private let titleLabel: NSTextField
    private let bodyLabel: NSTextField
    private let appLabel: NSTextField
    private(set) var actionButton: HBtn?

    override var isFlipped: Bool { true }

    init(text: String, title: String = "Harbor", kind: ToastKind = .info,
         action: String? = nil, ttl: TimeInterval? = nil,
         onAction: (() -> Void)? = nil, onDismiss: (() -> Void)? = nil,
         onBody: (() -> Void)? = nil,
         onStart: ((TimeInterval) -> Void)? = nil,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock; self.kind = kind; self.reduceMotion = reduceMotion
        self.onAction = onAction; self.onDismiss = onDismiss; self.onBody = onBody
        self.onStart = onStart
        self.ttl = ttl ?? (action != nil && onAction != nil ? 9 : 6)
        titleLabel = ToastLabel(wrappingLabelWithString: title)
        bodyLabel = ToastLabel(wrappingLabelWithString: text)
        appLabel = ToastLabel(labelWithString: L("Harbor · 现在"))
        super.init(frame: .zero)
        setAccessibilityIdentifier("operation-toast")
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title + ": " + text)
        wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        layer?.cornerRadius = 14
        layer?.shadowColor = Theme.RGBA(0x141e37).color.cgColor
        layer?.shadowOpacity = 0.3
        // CSS's 34px blur corresponds to a 17pt Gaussian radius.
        layer?.shadowRadius = 17
        layer?.shadowOffset = CGSize(width: 0, height: -10)
        backdrop.blendingMode = .withinWindow
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 14
        backdrop.layer?.masksToBounds = true
        backdrop.setAccessibilityIdentifier("toast-backdrop")
        addSubview(backdrop)
        // NSVisualEffectView owns its backing layer's background. Keep the
        // prototype's 96% skin surface in a separate layer above the native blur.
        surface.wantsLayer = true
        surface.setAccessibilityIdentifier("toast-surface")
        surface.layer?.hbBgResolver = { [weak self] in
            self?.backdrop.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)
            self?.refreshBodyColor()
            return Theme.card.color.withAlphaComponent(0.96).cgColor
        }
        surface.layer?.cornerRadius = 14
        surface.layer?.borderWidth = 1
        surface.layer?.hbBorder = "overlayBorder"
        addSubview(surface)
        icon.wantsLayer = true
        icon.setAccessibilityIdentifier("toast-icon")
        icon.layer?.cornerRadius = 8
        icon.layer?.hbBg = kind == .ok ? "green" : kind == .err ? "red" : "blue"
        let glyph = NSImageView(image: hbIcon(kind == .ok ? "check" : kind == .err ? "x" : "info",
                                             size: 15, tint: .white))
        glyph.frame = NSRect(x: 7.5, y: 7.5, width: 15, height: 15)
        icon.addSubview(glyph)
        addSubview(icon)
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .bold)
        titleLabel.hbText = "text"
        bodyLabel.font = .systemFont(ofSize: 12)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 16.8; paragraph.maximumLineHeight = 16.8
        paragraph.lineBreakMode = .byWordWrapping
        bodyLabel.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text2.color,
            .paragraphStyle: paragraph])
        bodyLabel.hbText = "text2"
        appLabel.font = .systemFont(ofSize: 10.5)
        appLabel.hbText = "text3"
        for (field, id) in [(titleLabel, "toast-title"), (bodyLabel, "toast-body"), (appLabel, "toast-source")] {
            field.setAccessibilityIdentifier(id)
            field.maximumNumberOfLines = 0
            addSubview(field)
        }
        if let action, onAction != nil {
            let button = HBtn(action, style: .primary, sm: true)
            button.setAccessibilityIdentifier("toast-action")
            button.onTap = { [weak self] in self?.fire() }
            addSubview(button)
            actionButton = button
        }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                if self?.reduceMotion() == true { self?.stopAnimations() }
            }
    }
    required init?(coder: NSCoder) { nil }

    private func refreshBodyColor() {
        // NSTextField.textColor does not replace an explicit foreground run.
        // Keep the paragraph metrics while recoloring the displayed content.
        let text = NSMutableAttributedString(attributedString: bodyLabel.attributedStringValue)
        if text.length > 0 {
            text.addAttribute(.foregroundColor, value: Theme.text2.color, range: NSRange(location: 0, length: text.length))
            bodyLabel.attributedStringValue = text
        }
    }
    private func height(_ field: NSTextField, width: CGFloat) -> CGFloat {
        ceil(field.attributedStringValue.boundingRect(
            with: NSSize(width: max(1, width - 4), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 2
    }
    func cardHeight(width: CGFloat) -> CGFloat {
        let textWidth = max(40, width - 28 - 30 - 22 - appLabel.intrinsicContentSize.width)
        return 24 + max(30, height(titleLabel, width: textWidth) + 2 +
            height(bodyLabel, width: textWidth) + (actionButton == nil ? 0 : 7 + 28))
    }
    override func layout() {
        super.layout()
        backdrop.frame = bounds
        surface.frame = bounds
        icon.frame = NSRect(x: 14, y: 12, width: 30, height: 30)
        let sourceWidth = appLabel.intrinsicContentSize.width
        let textWidth = max(40, bounds.width - 28 - 30 - 22 - sourceWidth)
        let titleHeight = height(titleLabel, width: textWidth)
        let bodyHeight = height(bodyLabel, width: textWidth)
        titleLabel.frame = NSRect(x: 55, y: 12, width: textWidth, height: titleHeight)
        bodyLabel.frame = NSRect(x: 55, y: titleLabel.frame.maxY + 2, width: textWidth, height: bodyHeight)
        appLabel.frame = NSRect(x: bounds.width - 14 - sourceWidth, y: 12, width: sourceWidth, height: 15)
        if let actionButton {
            actionButton.frame = NSRect(x: 55, y: bodyLabel.frame.maxY + 7,
                width: min(textWidth, max(52, actionButton.intrinsicContentSize.width + 22)), height: 28)
        }
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    func start() {
        guard phase == .pending else { return }
        phase = .visible; startedAt = clock()
        let callback = onStart; onStart = nil; callback?(startedAt + ttl)
        guard phase == .visible else { return }
        window?.invalidateCursorRects(for: self)
        animate(entering: true)
        schedule(after: ttl)
    }
    private func schedule(after delay: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.tick() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    /// Deadline checks also run on click, so a blocked runloop cannot extend Undo.
    func tick() {
        if phase == .visible, clock() >= startedAt + ttl {
            phase = .exiting; exitingAt = clock()
            window?.invalidateCursorRects(for: self)
            onAction = nil; onBody = nil; actionButton?.isEnabled = false
            let callback = onDismiss; onDismiss = nil; callback?()
            guard phase == .exiting else { return }
            animate(entering: false)
            schedule(after: Self.removalDelay)
        }
        if phase == .exiting, clock() >= exitingAt + Self.removalDelay { removeCard() }
    }
    private func fire() {
        tick()
        guard phase == .visible, let action = onAction else { return }
        onAction = nil; actionButton?.isEnabled = false
        // Reentrant callbacks cannot execute the action a second time.
        phase = .removed
        action()
        finishDismissal()
    }
    func dismiss() {
        guard phase != .removed else { return }
        phase = .removed
        finishDismissal()
    }
    private func removeCard() {
        phase = .removed
        finishDismissal()
    }
    private func finishDismissal() {
        window?.invalidateCursorRects(for: self)
        timer?.invalidate(); timer = nil
        onAction = nil; onBody = nil
        onStart = nil
        stopAnimations()
        let callback = onDismiss; onDismiss = nil
        removeFromSuperview()
        let removed = onRemove; onRemove = nil
        removed?()
        callback?()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        tick()
        guard phase == .visible else { return nil }
        // NSView hit-test points are in the parent's coordinates. The model is
        // already at rest during entry; match the moving button's presentation.
        let translation = layer?.presentation()?.transform.m41 ?? 0
        return super.hitTest(NSPoint(x: point.x - translation, y: point.y))
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if phase == .visible, clock() < startedAt + ttl { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        tick()
        guard phase == .visible else { return }
        let body = onBody; onBody = nil
        dismiss(); body?()
    }
    private func animate(entering: Bool) {
        let timing = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        let duration = entering ? Self.entryDuration : Self.exitDuration
        let movement = CABasicAnimation(keyPath: "transform.translation.x")
        movement.fromValue = entering ? 30 : (layer?.presentation()?.transform.m41 ?? 0)
        movement.toValue = entering ? 0 : 40
        movement.duration = duration; movement.timingFunction = timing
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = entering ? 0 : (layer?.presentation()?.opacity ?? 1)
        opacity.toValue = entering ? 1 : 0
        opacity.duration = duration; opacity.timingFunction = timing
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: "toast-movement")
        layer?.removeAnimation(forKey: "toast-opacity")
        layer?.transform = CATransform3DMakeTranslation(entering ? 0 : 40, 0, 0)
        layer?.opacity = entering ? 1 : 0
        if !reduceMotion() {
            layer?.add(movement, forKey: "toast-movement")
            layer?.add(opacity, forKey: "toast-opacity")
        }
        CATransaction.commit()
    }
    private func stopAnimations() {
        layer?.removeAnimation(forKey: "toast-movement")
        layer?.removeAnimation(forKey: "toast-opacity")
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, phase != .pending, phase != .removed { dismiss() }
    }
    override func viewDidHide() { super.viewDidHide(); stopAnimations() }
    #if DEBUG
    var devState: [String: Any] {
        ["phase": phase.rawValue, "ttl": ttl, "age": max(0, clock() - startedAt),
         "kind": kind.rawValue, "title": titleLabel.stringValue, "body": bodyLabel.stringValue,
         "frame": NSStringFromRect(convert(bounds, to: nil)),
         "entryDuration": Self.entryDuration, "exitDuration": Self.exitDuration,
         "removalDelay": Self.removalDelay, "actionEnabled": actionButton?.isEnabled ?? false,
         "opacity": layer?.presentation()?.opacity ?? layer?.opacity ?? 1,
         "translationX": layer?.presentation()?.transform.m41 ?? layer?.transform.m41 ?? 0]
    }
    #endif
    deinit {
        timer?.invalidate()
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
    }
}

/// A transparent host passes clicks through the space between cards.
private final class OperationToastHost: NSView {
    private var cards: [SftpToast] = []
    private var closeObserver: NSObjectProtocol?
    func attach(to window: NSWindow) {
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
            object: window, queue: .main) { [weak self] _ in self?.dismissAll() }
    }
    func append(_ card: SftpToast) {
        cards.append(card); addSubview(card)
        card.onRemove = { [weak self, weak card] in
            guard let self else { return }
            self.cards.removeAll { $0 === card }
            if self.cards.isEmpty { self.removeFromSuperview() }
            else { self.needsLayout = true }
        }
        needsLayout = true; layoutSubtreeIfNeeded(); card.start()
    }
    override func layout() {
        super.layout()
        let width = min(340, max(1, bounds.width - 28))
        var y: CGFloat = bounds.maxY - 60
        for card in cards {
            let height = card.cardHeight(width: width)
            card.frame = NSRect(x: bounds.maxX - 14 - width, y: y - height, width: width, height: height)
            card.needsLayout = true
            y -= height + 10
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
    func dismissAll(from source: NSView? = nil) {
        for card in cards where source == nil || card.source === source { card.dismiss() }
    }
    deinit {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }
}

enum OperationFeedback {
    static func info(_ body: String, in view: NSView, kind: ToastKind = .info) {
        show(SftpToast(text: body, kind: kind), from: view)
    }
    @discardableResult
    static func write(_ text: String, to url: URL, success: String, in view: NSView) -> Bool {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            info(success, in: view)
            return true
        } catch {
            info(String(format: L("导出失败：%@\n%@"), url.lastPathComponent,
                        error.localizedDescription), in: view, kind: .err)
            return false
        }
    }
    static func show(_ card: SftpToast, from source: NSView) {
        let owner = source.window ?? NSApp.windows.compactMap { $0 as? MainWindow }
            .first { $0.ownsFeedbackSource(source) }
        guard let window = owner, let root = window.contentView else { card.dismiss(); return }
        let host: OperationToastHost
        if let existing = root.subviews.compactMap({ $0 as? OperationToastHost }).first { host = existing }
        else {
            host = OperationToastHost(frame: root.bounds)
            host.autoresizingMask = [.width, .height]
            root.addSubview(host)
            host.attach(to: window)
        }
        card.source = source
        host.append(card)
    }
    static func dismiss(from source: NSView) {
        let owner = source.window ?? NSApp.windows.compactMap { $0 as? MainWindow }
            .first { $0.ownsFeedbackSource(source) }
        owner?.contentView?.subviews.compactMap { $0 as? OperationToastHost }
            .forEach { $0.dismissAll(from: source) }
    }
    static func dismissAll(in window: NSWindow) {
        window.contentView?.subviews.compactMap { $0 as? OperationToastHost }
            .forEach { $0.dismissAll() }
    }
}
