import AppKit
import HarborKit

/// .theme-card keeps its halo outside the border, so selection never changes
/// the card's content size or the two-column layout.
final class AppearanceThemeButton: NSButton {
    let theme: TermTheme
    private let halo = CAShapeLayer()
    private lazy var colorMotion = ControlColorMotion(in:self)
    private var heightConstraint: NSLayoutConstraint!
    private var previewHeight: CGFloat = 52
    private let lines = ["nian@host:~$ ai-task", "✔ Task completed (6.1s)"]
    static let height: CGFloat = 96
    var previewRect: NSRect {
        NSRect(x: 9.5, y: 9.5, width: max(0, bounds.width-19), height: previewHeight)
    }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 136, height: previewHeight+44) }
    override var state: NSControl.StateValue {
        didSet { updateSelection(animated:true) }
    }
    var displayedColors: [NSColor] {
        colorMotion.colors.isEmpty ? selectionColors : colorMotion.colors
    }
    private var selectionColors: [NSColor] {
        [(state == .on ? Theme.blue : Theme.line).color,
         (state == .on ? Theme.blue : Theme.text).color]
    }
    init(theme: TermTheme) {
        self.theme = theme
        super.init(frame: .zero)
        title = theme.name
        isBordered = false
        setButtonType(.onOff)
        setAccessibilityLabel(theme.name)
        setAccessibilityIdentifier("appearance-theme-" + theme.id)
        toolTip = ([theme.name] + lines).joined(separator: "\n")
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.hbBgResolver = { [weak self] in self?.updateSelection(animated:false); return NSColor.clear.cgColor }
        if #available(macOS 14, *) { clipsToBounds = false }
        halo.fillColor = nil
        halo.lineWidth = 3
        halo.strokeColor = Theme.blue.color.withAlphaComponent(0.14).cgColor
        layer?.addSublayer(halo)
        heightConstraint = heightAnchor.constraint(equalToConstant: Self.height)
        heightConstraint.isActive = true
        updateSelection(animated:false)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        if bounds.width > 50 {
            let heights = textHeights(width: max(1, previewRect.width-22))
            let required = max(52, heights.reduce(0,+)+3+20)
            if abs(required-previewHeight) > 0.5 {
                previewHeight = required
                heightConstraint.constant = required+44
                invalidateIntrinsicContentSize()
                needsDisplay = true
            }
        }
        halo.frame = bounds
        halo.path = CGPath(roundedRect: bounds.insetBy(dx: -1.5, dy: -1.5),
            cornerWidth: 12.5, cornerHeight: 12.5, transform: nil)
    }
    private func updateSelection(animated:Bool) {
        halo.strokeColor=Theme.blue.color.withAlphaComponent(0.14).cgColor
        colorMotion.set(selectionColors,animated:animated)
        let target:Float = state == .on ? 1 : 0
        let current = halo.presentation()?.opacity ?? halo.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        halo.opacity = target; halo.removeAnimation(forKey:"harbor-theme-halo")
        if animated, window?.isVisible == true, !isHiddenOrHasHiddenAncestor,
           !ViewEntrance.reduceMotion, abs(current-target)>0.001 {
            let fade = CABasicAnimation(keyPath:"opacity")
            fade.fromValue = current; fade.toValue = target; fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:halo,key:"harbor-theme-halo",owner:self)
        }
        CATransaction.commit(); needsDisplay = true
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateSelection(animated:false) }
    override func viewDidHide() {
        super.viewDidHide(); ViewEntrance.cancel(in:self); updateSelection(animated:false)
    }
    private var previewParagraph: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        return paragraph
    }
    private func textHeights(width: CGFloat) -> [CGFloat] {
        lines.map { text in
            ceil((text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin,.usesFontLeading], attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
                    .paragraphStyle: previewParagraph]).height)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on, colors = displayedColors
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                   xRadius: 10.25, yRadius: 10.25)
        Theme.card.color.setFill(); outline.fill()
        outline.lineWidth = 1.5
        colors[0].setStroke(); outline.stroke()
        let sample = previewRect
        theme.bg.color.setFill()
        NSBezierPath(roundedRect: sample, xRadius: 8, yRadius: 8).fill()
        let font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        let heights = textHeights(width: max(1,sample.width-22))
        var textY = sample.minY+10
        for (index, text, color) in [(0, lines[0], theme.cursor), (1, lines[1], theme.dim)] {
            let attributed = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color.color, .paragraphStyle: previewParagraph])
            attributed.draw(with: NSRect(x: sample.minX+11,
                y: textY, width: max(0, sample.width-22), height: heights[index]),
                options: [.usesLineFragmentOrigin,.usesFontLeading])
            textY += heights[index]+3
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: colors[1]]
        let nameOrigin = NSPoint(x: sample.minX+3, y: sample.maxY+8)
        let nameWidth = (theme.name as NSString).size(withAttributes: attributes).width
        (theme.name as NSString).draw(at: nameOrigin, withAttributes: attributes)
        if selected {
            hbIcon("check", size: 12, tint: Theme.blue.color).draw(in:
                NSRect(x: nameOrigin.x+nameWidth+6, y: nameOrigin.y+1.5, width: 12, height: 12))
        }
    }
}
