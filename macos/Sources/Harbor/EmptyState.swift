import AppKit
import HarborKit

/// Draw in view coordinates so the light-to-dark direction and rounded clip
/// survive flipped hosts, resizing, and live theme changes alike.
private final class EmptyStateTile: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space,
                colors: [Theme.subtle.color.cgColor, Theme.btn.color.cgColor] as CFArray,
                locations: [0, 1]) else { return }
        context.saveGState()
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.clip()
        context.drawLinearGradient(gradient, start: CGPoint(x: bounds.midX, y: bounds.minY),
            end: CGPoint(x: bounds.midX, y: bounds.maxY), options: [])
        context.restoreGState()
        context.saveGState()
        context.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: 13.5, cornerHeight: 13.5, transform: nil))
        context.setStrokeColor(Theme.line.color.cgColor)
        context.setLineWidth(1)
        context.strokePath()
        context.restoreGState()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); needsDisplay = true
    }
}

/// `.empty` defaults; inline page padding deliberately replaces bottom:60.
func vEmptyState(icon: String, title: String, sub: String? = nil,
                 padding: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 60, right: 0),
                 actions: NSView? = nil, iconSize: CGFloat = 24, actionSpacing: CGFloat = 14) -> NSView {
    let stack = VFlippedStack()
    stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 8
    stack.edgeInsets = padding
    stack.setAccessibilityIdentifier("empty-state")
    let tile = EmptyStateTile(frame: NSRect(x: 0, y: 0, width: 58, height: 58))
    tile.setAccessibilityIdentifier("empty-state-tile")
    let image = NSImageView(frame: NSRect(x: (58-iconSize)/2, y: (58-iconSize)/2, width: iconSize, height: iconSize))
    image.image = hbIcon(icon, size: iconSize, tint: Theme.dyn("text2"))
    tile.addSubview(image)
    tile.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([tile.widthAnchor.constraint(equalToConstant: 58),
                                 tile.heightAnchor.constraint(equalToConstant: 58)])
    stack.addArrangedSubview(tile)
    stack.setCustomSpacing(16, after: tile) // gap:8 + icon margin-bottom:8
    let heading = vLabel(title)
    heading.hbText = "text"
    heading.font = .systemFont(ofSize: 15, weight: .bold)
    stack.addArrangedSubview(heading)
    if let sub {
        let label = vWrappedLabel(sub, font: .systemFont(ofSize: 12.5), token: "text3", lineHeight: 20,
            alignment: .center)
        label.setAccessibilityIdentifier("empty-state-subtitle")
        label.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(label)
        let preferredWidth = label.widthAnchor.constraint(equalToConstant: 380)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([label.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            label.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor,
                constant: -padding.left-padding.right), preferredWidth])
    }
    if let actions {
        if let previous = stack.arrangedSubviews.last { stack.setCustomSpacing(actionSpacing, after: previous) }
        stack.addArrangedSubview(actions)
    }
    return stack
}
