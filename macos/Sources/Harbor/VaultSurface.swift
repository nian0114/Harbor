import AppKit
import HarborKit

func vSurfaceShadow(hovered: Bool = false, flipped: Bool) -> NSShadow {
    let shadow = NSShadow()
    shadow.shadowColor = Theme.c(hovered ? "shadow-hover-color" : "shadow-card-color").color
    shadow.shadowBlurRadius = hovered ? (Theme.isDark ? 11 : 9) : (Theme.isDark ? 1.5 : 1)
    shadow.shadowOffset = NSSize(width: 0, height: (flipped ? 1 : -1) * (hovered ? (Theme.isDark ? 8 : 6) : 1))
    return shadow
}

func vApplySurfaceShadow(_ view: NSView, hovered: Bool = false) {
    // Keep the AppKit view shadow so attachment cannot overwrite the layer;
    // resolve it through the same weak registry as colors on a later skin change.
    view.hbShadowResolver = { [weak view] in
        guard let view else { return nil }
        return vSurfaceShadow(hovered: hovered, flipped: view.isFlipped)
    }
}

func vUpdateSurfaceShadow(_ view: NSView, radius: CGFloat) {
    view.layer?.shadowPath = CGPath(roundedRect: view.bounds,
        cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Keep the outer shadow separate from the table/header's rounded clipping.
class VCardSurface: NSView {
    let contentSurface = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = false
        contentSurface.wantsLayer = true
        contentSurface.layer?.cornerRadius = 10
        contentSurface.layer?.masksToBounds = true
        contentSurface.layer?.hbBg = "card"
        contentSurface.layer?.borderWidth = 1
        // The prototype's collapsed table clips its declared outer border;
        // the visible one-pixel rim is the card background, even above the
        // tinted header. A card-border stroke would add a darker edge.
        contentSurface.layer?.hbBorder = "card"
        contentSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentSurface)
        NSLayoutConstraint.activate([
            contentSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentSurface.topAnchor.constraint(equalTo: topAnchor),
            contentSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        vApplySurfaceShadow(self)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        vUpdateSurfaceShadow(self, radius: 10)
    }
}

final class VPanelHeading: NSStackView {
    init(_ title: String, icon: String) {
        super.init(frame: .zero)
        let label = vSectionTitle(title)
        label.font = .systemFont(ofSize: 13.5, weight: .bold)
        let image = NSImageView(image: hbIcon(icon, size: IconMetrics.regular, tint: Theme.dyn("text2")))
        image.setContentHuggingPriority(.required, for: .horizontal)
        alignment = .centerY
        spacing = 8
        addArrangedSubview(image); addArrangedSubview(label)
    }
    required init?(coder: NSCoder) { nil }
}
