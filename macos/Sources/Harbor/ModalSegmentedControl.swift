import AppKit
import HarborKit

/// Theme-aware permission choices; native buttons retain keyboard/AX actions.
final class ModalSegmentedControl: NSControl {
    private var buttons: [Choice] = []
    var selectedIndex = 0 { didSet { refresh() } }
    override var isEnabled: Bool { didSet { refresh() } }
    init(_ titles: [String]) {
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
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 38) }
    override func layout() {
        super.layout()
        let width = max(0, (bounds.width-6-CGFloat(max(0, buttons.count-1))*4)/CGFloat(max(1, buttons.count)))
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: 3+CGFloat(index)*(width+4), y: 3, width: width, height: 32)
        }
    }
    private func refresh() {
        for (index, button) in buttons.enumerated() {
            button.isEnabled = isEnabled; button.selected = index == selectedIndex
            button.setAccessibilityValue(index == selectedIndex ? 1 : 0)
        }
    }
    private final class Choice: HBtn {
        var selected = false { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            if selected {
                Theme.card.color.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
            }
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail
            (titleText as NSString).draw(in: NSRect(x: 5, y: (bounds.height-18)/2, width: max(0, bounds.width-10), height: 18),
                withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                    .foregroundColor: Theme.color(selected ? "blue" : "text2"), .paragraphStyle: paragraph])
        }
    }
}
