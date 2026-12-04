import AppKit
import HarborKit

/// 原型 .e2ee-banner：绿→蓝渐变底、#cdebd9 描边、锁图标、右侧恢复码按钮。
final class E2eeBannerView: NSView {
    private let grad = CAGradientLayer()
    init(title: String, subtitle: String, actionTitle: String,
         target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        grad.startPoint = CGPoint(x: 0, y: 0.5)
        grad.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.insertSublayer(grad, at: 0)
        layer?.hbBgResolver = { [weak self] in
            self?.recolor()
            return NSColor.clear.cgColor
        }

        // The final .ic.xl rule overrides the lock wrapper's22px font size.
        let ico = NSImageView(image: hbIcon("lock", size: 26, tint: Theme.dyn("greenPillFg")))
        ico.setContentHuggingPriority(.required, for: .horizontal)
        let titleFont=NSFont.systemFont(ofSize:13.5,weight:.bold),bodyFont=NSFont.systemFont(ofSize:12)
        let t1 = vWrappedLabel(title,font:titleFont,token:"text")
        t1.attributedStringValue = vSystemText(title,font:titleFont,
            fallbackFont:NSFont(name:"PingFangSC-Semibold",size:13.5) ?? titleFont)
        let t2 = vWrappedLabel(subtitle,font:bodyFont,token:"text2",lineHeight:18)
        t2.attributedStringValue = vSystemText(subtitle,font:bodyFont,
            fallbackFont:NSFont(name:"PingFangSC-Regular",size:12) ?? bodyFont,lineHeight:18)
        t1.usesGrayscaleText=true;t2.usesGrayscaleText=true
        let txt = NSStackView(views: [t1, t2])
        txt.orientation = .vertical; txt.spacing = 2; txt.alignment = .leading
        txt.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let btn = HBtn(actionTitle, style: .gray, sm: true)
        // .btn.sm uses the same Arial12 / public CJK Medium as other
        // measured HTML buttons, with5px/10px padding and no fixed height.
        btn.contentFontOverride=NotificationTypography.buttonFont
        btn.usesMeasuredContent=true;btn.usesGrayscaleText=true
        btn.target = target; btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: btn.paddedContentSize.width).isActive = true
        btn.heightAnchor.constraint(equalToConstant: btn.paddedContentSize.height).isActive = true
        let row = NSStackView(views: [ico, txt, btn])
        row.orientation = .horizontal; row.spacing = 12; row.alignment = .centerY
        // Fill the text column so the action stays at the trailing padding
        // edge and wrapped labels receive the new width when resizing back.
        row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            ico.widthAnchor.constraint(equalToConstant: 26), ico.heightAnchor.constraint(equalToConstant: 26),
            t1.widthAnchor.constraint(equalTo: txt.widthAnchor), t2.widthAnchor.constraint(equalTo: txt.widthAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 19),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -19),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 15),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -15),
        ])
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        grad.frame = bounds
        recolor()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }
    private func recolor() {
        grad.colors = [Theme.greenPillBg.color.cgColor, Theme.hintBlueBg.color.cgColor]
        layer?.borderColor = Theme.c("shareBannerLine").color.cgColor
    }
}
