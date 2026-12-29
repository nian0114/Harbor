import AppKit
import HarborKit

/// Theme-aware single selection; native buttons retain keyboard/AX actions.
final class ModalSegmentedControl: NSControl {
    enum Sizing { case equal, content }
    private let sizing: Sizing
    private var buttons: [Choice] = []
    var selectedIndex = 0 { didSet { refresh() } }
    override var isEnabled: Bool { didSet { refresh() } }
    init(_ titles: [String], sizing: Sizing = .equal) {
        self.sizing = sizing
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = 9; layer?.hbBg = "surface-3"
        font = .systemFont(ofSize: 12.5, weight: .semibold)
        setAccessibilityRole(.radioGroup)
        for (index, title) in titles.enumerated() {
            let button = Choice(title, style: .ghost, sm: true)
            button.setAccessibilityRole(.radioButton); button.setAccessibilityLabel(title)
            button.onTap = { [weak self] in
                guard let self, self.isEnabled, !self.isHiddenOrHasHiddenAncestor else { return }
                self.selectedIndex = index
                self.sendAction(self.action, to: self.target)
            }
            buttons.append(button); addSubview(button)
        }
        heightAnchor.constraint(equalToConstant: 38).isActive = true
        refresh()
    }
    required init?(coder: NSCoder) { nil }
    private var contentWidths: [CGFloat] {
        buttons.map { ceil(($0.titleText as NSString).size(withAttributes: [.font: Choice.labelFont]).width) + 24 }
    }
    override var intrinsicContentSize: NSSize {
        let width = sizing == .content ? contentWidths.reduce(0,+) + 6 + CGFloat(max(0,buttons.count-1))*2 : NSView.noIntrinsicMetric
        return NSSize(width: width, height: 38)
    }
    override func layout() {
        super.layout()
        let gap: CGFloat = sizing == .content ? 2 : 4
        let widths = sizing == .content ? contentWidths : Array(repeating: CGFloat(1), count: buttons.count)
        let available = max(0, bounds.width-6-CGFloat(max(0,buttons.count-1))*gap)
        let scale = available / max(1,widths.reduce(0,+))
        var x: CGFloat = 3
        for (button, width) in zip(buttons,widths) {
            button.frame = NSRect(x: x, y: 3, width: width*scale, height: 32)
            x = button.frame.maxX + gap
        }
    }
    private func refresh() {
        for (index, button) in buttons.enumerated() {
            button.isEnabled = isEnabled; button.selected = index == selectedIndex
            button.setAccessibilityValue(index == selectedIndex ? 1 : 0)
        }
    }
    private final class Choice: HBtn {
        static let labelFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        var selected = false { didSet { if oldValue != selected { refreshColors(animated: true) } } }
        private var choiceHovered = false
        private var themeSignature = ""
        private lazy var colorMotion: ControlColorMotion = {
            let motion = ControlColorMotion(in: self, duration: 0.15)
            motion.onUpdate = { [weak self] in self?.needsDisplay = true }
            return motion
        }()
        private func refreshColors(animated: Bool) {
            themeSignature = (Theme.appThemeID ?? "") + String(Theme.isDark)
            let card = Theme.card.color, shadow = Theme.color("shadow-card-color")
            colorMotion.set([selected ? card : card.withAlphaComponent(0),
                Theme.color(selected ? "blue" : choiceHovered ? "text" : "text2"),
                selected ? shadow : shadow.withAlphaComponent(0)], animated: animated)
            needsDisplay = true
        }
        override func mouseEntered(with event: NSEvent) {
            guard isEnabled else { return }; choiceHovered = true; refreshColors(animated: true)
        }
        override func mouseExited(with event: NSEvent) { choiceHovered = false; refreshColors(animated: true) }
        override func viewDidHide() { super.viewDidHide(); choiceHovered = false; refreshColors(animated: false) }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { choiceHovered = false }; refreshColors(animated: false)
        }
        override func draw(_ dirtyRect: NSRect) {
            if colorMotion.colors.count != 3 || themeSignature != (Theme.appThemeID ?? "") + String(Theme.isDark) {
                refreshColors(animated: false)
            }
            let colors = colorMotion.colors
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow(); shadow.shadowColor = colors[2]
            shadow.shadowOffset = NSSize(width: 0, height: -1); shadow.shadowBlurRadius = 2; shadow.set()
            colors[0].setFill(); NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
            NSGraphicsContext.restoreGraphicsState()
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail
            (titleText as NSString).draw(in: NSRect(x: 5, y: (bounds.height-18)/2, width: max(0, bounds.width-10), height: 18),
                withAttributes: [.font: Self.labelFont,
                    .foregroundColor: colors[1], .paragraphStyle: paragraph])
        }
    }
}
