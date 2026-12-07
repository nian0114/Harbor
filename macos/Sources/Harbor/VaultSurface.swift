import AppKit
import HarborKit

/// `.toolbar`: a standard36pt field determines the row, with12pt padding
/// above/below. Known Hosts overrides only the bottom padding to4pt.
enum VaultToolbarLayout {
    static let fieldHeight: CGFloat = 36
    static func controlY(height: CGFloat, in bounds: NSRect,
                         rowHeight: CGFloat = fieldHeight) -> CGFloat {
        bounds.maxY - 12 - (rowHeight + height) / 2
    }
    static func scrollFrame(in bounds: NSRect, rowHeight: CGFloat = fieldHeight,
                            bottomPadding: CGFloat = 12) -> NSRect {
        NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
            height: max(0, bounds.height - 12 - rowHeight - bottomPadding))
    }
}

/// Match the desktop prototype's content viewport even when the system's
/// preferred scroller style would reserve a legacy gutter.
func vConfigurePageScrolling(_ scroll: NSScrollView) {
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = true
}

/// CSS shadow-pop has a broad cast and a small contact shadow in light skins.
/// Keep the latter outside the rounded surface, including translucent Toasts:
/// adding a second opaque card would hide the native backdrop material.
func vApplyPopupShadow(_ view: NSView, radius: CGFloat, titlebar: Bool = false) {
    view.wantsLayer = true
    let contact = CALayer()
    contact.name = "harbor-pop-contact"
    contact.masksToBounds = false
    // A silhouette gives Core Animation drawable content for the shadow.
    // The even-odd mask below removes its entire fill from the final image.
    contact.backgroundColor = NSColor.black.cgColor
    contact.cornerRadius = radius
    contact.mask = CAShapeLayer()
    view.layer?.insertSublayer(contact, at: 0)
    view.hbShadowResolver = { [weak view, contact] in
        guard let view else { return nil }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if titlebar {
            let id = (Theme.resolvedAppTheme ?? AppTheme.for(nil).variant(dark:Theme.isDark)).id
            let light = id == "nordic-mist", warm = id == "warm-sand", classic = id == "harbor-light"
            contact.shadowColor = Theme.c("tab-menu-shadow-contact-color").color.cgColor
            contact.shadowOpacity = 1; contact.shadowRadius = light ? 2 : 1.5
            contact.shadowOffset = CGSize(width:0,height:view.isFlipped ? 1 : -1)
            let broad = NSShadow(); broad.shadowColor = Theme.c("tab-menu-shadow-color").color
            broad.shadowBlurRadius = light ? 21 : (warm || classic) ? 23 : 26
            broad.shadowOffset = NSSize(width:0,height:(view.isFlipped ? 1 : -1)*(light ? 16 : (warm || classic) ? 18 : 20))
            return broad
        }
        let color = Theme.c("shadow-pop-color")
        contact.shadowColor = color.withAlpha(0.08).color.cgColor
        contact.shadowOpacity = Theme.isDark ? 0 : 1
        contact.shadowRadius = 2 // CSS blur4.
        contact.shadowOffset = CGSize(width: 0, height: view.isFlipped ? 1 : -1)
        let broad = NSShadow()
        broad.shadowColor = color.color
        broad.shadowBlurRadius = Theme.isDark ? 30 : 25 // CSS blur60/50.
        broad.shadowOffset = NSSize(width: 0, height: (view.isFlipped ? 1 : -1) * (Theme.isDark ? 22 : 18))
        return broad
    }
    vUpdatePopupShadow(view, radius: radius)
}

func vUpdatePopupShadow(_ view: NSView, radius: CGFloat, outline: CGPath? = nil) {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let path = outline ?? CGPath(roundedRect: view.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    view.layer?.shadowPath = path
    guard let contact = view.layer?.sublayers?.first(where: { $0.name == "harbor-pop-contact" }),
          let mask = contact.mask as? CAShapeLayer else { return }
    contact.frame = view.bounds
    let contactPath: CGPath
    if let outline {
        var local = CGAffineTransform(translationX: -view.bounds.minX, y: -view.bounds.minY)
        contactPath = outline.copy(using: &local) ?? path
    } else {
        contactPath = CGPath(roundedRect: contact.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    contact.shadowPath = contactPath
    // An even-odd hole excludes the interior without painting over its content.
    let padding: CGFloat = 128
    mask.frame = contact.bounds.insetBy(dx: -padding, dy: -padding)
    let outside = CGMutablePath()
    outside.addRect(mask.bounds)
    outside.addPath(contactPath, transform: CGAffineTransform(translationX: padding, y: padding))
    mask.path = outside; mask.fillRule = .evenOdd
}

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
    private static let titleFont = NSFont.systemFont(ofSize:13.5,weight:.bold)
    private static let cjkFont = NSFont(name:"PingFangSC-Semibold",size:13.5) ?? titleFont
    init(_ title: String, icon: String) {
        super.init(frame: .zero)
        let label = vSectionTitle(title)
        label.font = Self.titleFont
        label.attributedStringValue = vSystemText(title,font:Self.titleFont,fallbackFont:Self.cjkFont,breakMode:.byTruncatingTail)
        (label as? InheritingTextField)?.usesGrayscaleText = true
        let image = NSImageView(image: hbIcon(icon, size: IconMetrics.regular, tint: Theme.dyn("text2")))
        image.setContentHuggingPriority(.required, for: .horizontal)
        alignment = .centerY
        spacing = 8
        addArrangedSubview(image); addArrangedSubview(label)
    }
    required init?(coder: NSCoder) { nil }
}
