import AppKit
import CoreText
import HarborKit

/// CSS shadow-pop has a broad cast and a small contact shadow in light skins.
/// Keep the latter outside the rounded surface, including translucent Toasts:
/// adding a second opaque card would hide the native backdrop material.
func vApplyPopupShadow(_ view: NSView, radius: CGFloat) {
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

func vUpdatePopupShadow(_ view: NSView, radius: CGFloat) {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let path = CGPath(roundedRect: view.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    view.layer?.shadowPath = path
    guard let contact = view.layer?.sublayers?.first(where: { $0.name == "harbor-pop-contact" }),
          let mask = contact.mask as? CAShapeLayer else { return }
    contact.frame = view.bounds
    contact.shadowPath = CGPath(roundedRect: contact.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    // An even-odd hole excludes the interior without painting over its content.
    let padding: CGFloat = 128
    mask.frame = contact.bounds.insetBy(dx: -padding, dy: -padding)
    let outside = CGMutablePath()
    outside.addRect(mask.bounds)
    outside.addRoundedRect(in: contact.bounds.offsetBy(dx: padding, dy: padding), cornerWidth: radius, cornerHeight: radius)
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
    private static func titleText(_ title:String)->NSAttributedString {
        let text=NSMutableAttributedString(string:title,attributes:[.font:titleFont])
        // The hidden AppKit CJK fallback has a shorter line box and different
        // advances. Assign the browser's public face only to its CJK runs,
        // preserving SF for Latin in mixed titles such as the login heading.
        var offset=0
        for character in title {
            let part=String(character),length=part.utf16.count
            if part.unicodeScalars.contains(where:{
                (0x3400...0x9fff).contains($0.value) || (0xf900...0xfaff).contains($0.value)
                    || (0x3000...0x303f).contains($0.value) || (0xff00...0xff60).contains($0.value)
                    || (0x20000...0x2ebef).contains($0.value)
            }) { text.addAttribute(.font,value:cjkFont,range:NSRange(location:offset,length:length)) }
            offset+=length
        }
        let line=CTLineCreateWithAttributedString(text)
        var ascent:CGFloat=0,descent:CGFloat=0
        CTLineGetTypographicBounds(line,&ascent,&descent,nil)
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.minimumLineHeight=ascent.rounded()+descent.rounded()
        paragraph.maximumLineHeight=paragraph.minimumLineHeight
        text.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:text.length))
        return text
    }
    init(_ title: String, icon: String) {
        super.init(frame: .zero)
        let label = vSectionTitle(title)
        label.font = Self.titleFont
        label.attributedStringValue = Self.titleText(title)
        (label as? InheritingTextField)?.usesGrayscaleText = true
        let image = NSImageView(image: hbIcon(icon, size: IconMetrics.regular, tint: Theme.dyn("text2")))
        image.setContentHuggingPriority(.required, for: .horizontal)
        alignment = .centerY
        spacing = 8
        addArrangedSubview(image); addArrangedSubview(label)
    }
    required init?(coder: NSCoder) { nil }
}
