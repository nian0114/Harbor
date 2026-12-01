import AppKit
import HarborKit

final class AppearanceSlider: NSSlider {
    override var acceptsFirstResponder: Bool { isEnabled }
    private func step(_ direction: Double) -> Bool {
        guard isEnabled, numberOfTickMarks > 1 else { return false }
        let interval = (maxValue-minValue)/Double(numberOfTickMarks-1)
        let next = closestTickMarkValue(toValue: min(maxValue,max(minValue,doubleValue+direction*interval)))
        if abs(next-doubleValue) > 0.0001 {
            doubleValue = next
            sendAction(action, to: target)
        }
        return true
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 123,125: _ = step(-1)
        case 124,126: _ = step(1)
        default: super.keyDown(with: event)
        }
    }
    override func accessibilityPerformIncrement() -> Bool { step(1) }
    override func accessibilityPerformDecrement() -> Bool { step(-1) }
}

/// Keep NSSlider tracking, keyboard and accessibility behavior, with the
/// prototype's 5pt gradient track, 3pt corners and 17pt thumb.
final class AppearanceSliderCell: NSSliderCell {
    override var knobThickness: CGFloat { 17 }
    override func knobRect(flipped: Bool) -> NSRect {
        guard let controlView else { return .zero }
        let fraction = maxValue > minValue ? CGFloat((doubleValue-minValue)/(maxValue-minValue)) : 0
        return NSRect(x: max(0, controlView.bounds.width-17)*fraction,
                      y: (controlView.bounds.height-17)/2, width: 17, height: 17)
    }
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        guard let controlView else { return }
        let bar = NSRect(x: 8.5, y: (controlView.bounds.height-5)/2,
                         width: max(0, controlView.bounds.width-17), height: 5)
        let path = NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3)
        NSGradient(starting: Theme.blue.color, ending: Theme.RGBA(0x56c8e8).color)?.draw(in: path, angle: 0)
    }
    override func drawKnob(_ knobRect: NSRect) {
        let path = NSBezierPath(ovalIn: knobRect.insetBy(dx: 1, dy: 1))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = Theme.RGBA(0x141e37, 0.25).color
        shadow.shadowBlurRadius = 2 // CSS blur4 maps to a 2pt Gaussian radius.
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        Theme.blue.color.setStroke(); path.lineWidth = 2; path.stroke()
    }
    override func drawTickMarks() {}
}

func appearanceSlider(value: Double, min: Double, max: Double) -> NSSlider {
    let slider = AppearanceSlider()
    slider.cell = AppearanceSliderCell()
    slider.sliderType = .linear
    slider.isVertical = false
    slider.minValue = min; slider.maxValue = max; slider.doubleValue = value
    slider.translatesAutoresizingMaskIntoConstraints = false
    slider.heightAnchor.constraint(equalToConstant: 21).isActive = true
    return slider
}
