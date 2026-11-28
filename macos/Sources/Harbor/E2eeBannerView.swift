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
        recolor()

        let ico = NSImageView(image: hbIcon("lock", size: 22, tint: Theme.dyn("green")))
        ico.setContentHuggingPriority(.required, for: .horizontal)
        let t1 = vWrappedLabel(title, font: .systemFont(ofSize: 13.5, weight: .bold), token: "text", lineHeight: 19.575)
        t1.font = .systemFont(ofSize: 13.5, weight: .bold)
        t1.hbText = "text"
        let t2 = vWrappedLabel(subtitle, font: .systemFont(ofSize: 12), token: "text2", lineHeight: 18)
        t2.font = .systemFont(ofSize: 12)
        t2.hbText = "text2"
        let txt = NSStackView(views: [t1, t2])
        txt.orientation = .vertical; txt.spacing = 2; txt.alignment = .leading
        let btn = HBtn(actionTitle, style: .gray, sm: true)
        btn.target = target; btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: btn.intrinsicContentSize.width + 20).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let row = NSStackView(views: [ico, txt, btn])
        row.orientation = .horizontal; row.spacing = 12; row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            ico.widthAnchor.constraint(equalToConstant: 22), ico.heightAnchor.constraint(equalToConstant: 22),
            t1.widthAnchor.constraint(equalTo: txt.widthAnchor), t2.widthAnchor.constraint(equalTo: txt.widthAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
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
        if Theme.isDark {
            grad.colors = [Theme.greenPillBg.color.cgColor, Theme.hintBlueBg.color.cgColor]
            layer?.borderColor = Theme.hintBlueLine.color.cgColor
        } else {
            grad.colors = [Theme.RGBA(0xe9f8f0).color.cgColor, Theme.RGBA(0xe8f2fe).color.cgColor]
            layer?.borderColor = Theme.RGBA(0xcdebd9).color.cgColor
        }
    }
}
