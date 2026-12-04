import AppKit
import HarborKit

/// Only body-inherited foreground follows the 180ms CSS ease transition.
/// Backgrounds and explicit component colors keep their own presentation.
final class InheritedTextMotion {
    private let motion: ControlColorMotion
    private var target: Theme.RGBA
    init(in root: NSView, initial: Theme.RGBA) {
        target = initial
        motion = ControlColorMotion(in: root,duration: 0.18,reducedMotion:.preserve)
        motion.onUpdate = { [weak self] in self?.publish() }
        motion.set([initial.color],animated: false)
    }
    func change(to color: Theme.RGBA, animated: Bool) {
        target = color
        // ControlColorMotion retargets from its continuous current color and
        // leaves a running transition alone if a settings event repeats it.
        motion.set([color.color],animated: animated)
        publish()
    }
    var currentColor: NSColor { motion.colors.first ?? target.color }
    private func publish() {
        guard let color = currentColor.usingColorSpace(.sRGB) else { return }
        Theme.presentInheritedText(.init(r: Double(color.redComponent),g: Double(color.greenComponent),
            b: Double(color.blueComponent),a: Double(color.alphaComponent)),toward: target)
    }
}

/// Resolve inheritance after attachment/reparenting as well as theme frames.
final class InheritingTextField: NSTextField {
    /// Opt in for labels whose browser reference uses grayscale antialiasing.
    var usesGrayscaleText = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard usesGrayscaleText, let context = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect); return
        }
        context.saveGState()
        context.setShouldSmoothFonts(false)
        super.draw(dirtyRect)
        context.restoreGState()
    }
    private func refresh() {
        if hbText == "inherit" { textColor = Theme.inheritedTextColor(in: self) }
    }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }
}
