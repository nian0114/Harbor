import AppKit
import HarborKit

/// Presentation only. Sessions and their split ratios stay in Workspace.
final class CollaborationEmptyStage: NSView {
    private let outline=CAShapeLayer(), icon=NSImageView()
    private let title=NSTextField(labelWithString:""), hint=NSTextField(wrappingLabelWithString:"")
    let primary=HBtn("",style:.primary), secondary=HBtn("",style:.ghost)

    override init(frame:NSRect) {
        super.init(frame:frame)
        setAccessibilityIdentifier("collaboration-empty-stage")
        wantsLayer=true; layer?.cornerRadius=10
        outline.lineWidth=1.5; outline.fillColor=nil; outline.lineDashPattern=[6,4]
        layer?.addSublayer(outline)
        icon.wantsLayer=true; icon.layer?.cornerRadius=12
        title.font = .systemFont(ofSize:13.5,weight:.semibold); title.lineBreakMode = .byTruncatingTail
        hint.font = .systemFont(ofSize:12); hint.alignment = .center; hint.preferredMaxLayoutWidth=340
        primary.setAccessibilityIdentifier("collaboration-stage-primary")
        secondary.setAccessibilityIdentifier("collaboration-stage-secondary")
        let stack=NSStackView(views:[icon,title,hint,primary,secondary])
        stack.orientation = .vertical; stack.spacing=10; stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints=false; addSubview(stack)
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant:42),icon.heightAnchor.constraint(equalToConstant:42),
            stack.centerXAnchor.constraint(equalTo:centerXAnchor),stack.centerYAnchor.constraint(equalTo:centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant:340),stack.widthAnchor.constraint(lessThanOrEqualTo:widthAnchor,constant:-48)])
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        outline.frame=bounds
        outline.path=CGPath(roundedRect:bounds.insetBy(dx:0.75,dy:0.75),cornerWidth:9.25,cornerHeight:9.25,transform:nil)
        CATransaction.commit()
    }
    func applyTheme(_ theme:TermTheme) {
        layer?.backgroundColor=theme.bg.color.blended(withFraction:0.55,of:theme.bar.color)?.cgColor
        outline.strokeColor=theme.border.color.cgColor
        icon.layer?.backgroundColor=theme.line.color.cgColor
        icon.image=hbIcon("nodes",size:22,tint:theme.ansi[6].color)
        title.textColor=theme.fg.color; hint.textColor=theme.muted.color
    }
    func configure(background:Int,hasOtherPanes:Bool,external:Bool) {
        if background>0 {
            title.stringValue=String(format:L("已最小化 · %d 位成员仍在后台运行"),background)
            hint.stringValue=L("恢复后可继续使用原来的终端和分屏布局。")
            primary.titleText=L("恢复成员")
        } else if external {
            title.stringValue=L("成员正在其他标签页运行")
            hint.stringValue=L("切换到成员的原终端查看进度。")
            primary.titleText=L("查看成员终端")
        } else {
            title.stringValue=L("当前编队暂无活跃 Agent")
            hint.stringValue=L("添加成员后，可绑定已有终端或启动新终端。")
            primary.titleText=L("添加 Agent")
        }
        secondary.isHidden = !hasOtherPanes
        secondary.titleText=L("查看原分屏")
    }
}
