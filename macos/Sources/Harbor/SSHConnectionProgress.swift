import AppKit
import HarborKit

/// Two visual endpoints, driven by the five real connection events. A slow or
/// failed connection never completes because a presentation timer expired.
final class SSHConnectionProgress: NSView {
    static var titles: [String] { [L("解析"), "TCP", L("密钥交换"), L("认证"), "Shell"] }
    private(set) var current: Int?
    private(set) var failed = false
    private(set) var nodes: [NSView] = []
    private(set) var bars: [NSView] = []
    private let fill = NSView()
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("conn-progress")
        wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        let track = NSView(); track.wantsLayer = true; track.layer?.cornerRadius = 1.5
        track.layer?.backgroundColor = Theme.RGBA(0xd5dbe3).color.cgColor
        fill.wantsLayer = true; fill.layer?.hbBg = "blue"; track.addSubview(fill)
        addSubview(track); bars = [track]
        for (index, glyph) in ["refresh","terminal"].enumerated() {
            let node = NSView(); node.wantsLayer = true; node.layer?.cornerRadius = 17
            node.setAccessibilityIdentifier(index == 0 ? "conn-node-start" : "conn-node-end")
            node.setAccessibilityElement(true); node.setAccessibilityRole(.image)
            node.setAccessibilityLabel(index == 0 ? L("正在建立连接") : L("SSH 终端"))
            let image: NSView = index == 0 ? ConnectionSpinnerView() : NSImageView(image: hbIcon(glyph,size:17,tint:Theme.RGBA(0x687486).color))
            node.addSubview(image); addSubview(node); nodes.append(node)
        }
        refresh()
    }
    required init?(coder: NSCoder) { nil }
    func advance(to index: Int) { guard Self.titles.indices.contains(index) else { return }; current = index; failed = false; refresh() }
    func stop() { failed = true; refresh() }
    private func refresh() {
        let oldEndColor = nodes[1].layer?.presentation()?.backgroundColor ?? nodes[1].layer?.backgroundColor
        let complete = current == 4 && !failed
        nodes[1].layer?.removeAnimation(forKey:"harbor-node")
        if let image = nodes[1].subviews.first as? NSImageView {
            image.layer?.removeAnimation(forKey:"harbor-node-glyph")
            image.wantsLayer = true
            image.image = hbIcon("terminal",size:17,tint:complete ? .white : Theme.RGBA(0x687486).color)
            if complete,window?.isVisible == true,!ViewEntrance.reduceMotion {
                let fade = CATransition(); fade.type = .fade; fade.duration = 0.18
                fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(fade,to:image.layer!,key:"harbor-node-glyph")
            }
        }
        nodes[0].layer?.hbBgResolver = { [weak self] in (self?.failed == true ? Theme.red : Theme.blue).color.cgColor }
        nodes[1].layer?.hbBgResolver = { [weak self] in (self?.current == 4 && self?.failed == false ? Theme.blue : Theme.RGBA(0xd5dbe3)).color.cgColor }
        nodes[0].layer?.shadowColor = Theme.blue.color.cgColor
        nodes[0].layer?.shadowOpacity = 0.1; nodes[0].layer?.shadowRadius = 0; nodes[0].layer?.shadowOffset = .zero
        nodes[0].setAccessibilityValue(failed ? L("连接失败") : current.map { Self.titles[$0] } ?? L("等待"))
        nodes[1].setAccessibilityValue(complete ? L("已完成") : L("等待"))
        if let oldEndColor,complete,let layer = nodes[1].layer,window?.isVisible == true,!ViewEntrance.reduceMotion {
            let color = CABasicAnimation(keyPath:"backgroundColor"); color.fromValue = oldEndColor; color.toValue = Theme.blue.color.cgColor
            color.duration = 0.18; color.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(color,to:layer,key:"harbor-node")
        }
        (nodes[0].subviews.first as? StatusPulseView)?.pulsing = !failed && !complete
        needsLayout = true
    }
    override func layout() {
        super.layout()
        bars[0].frame = NSRect(x:17,y:15.5,width:max(0,bounds.width-34),height:3)
        let oldWidth = fill.frame.width
        fill.frame = NSRect(x:0,y:0,width:bars[0].bounds.width * CGFloat((current ?? -1)+1)/5,height:3)
        if let layer = fill.layer,window?.isVisible == true,abs(oldWidth-fill.frame.width)>0.5,!ViewEntrance.reduceMotion {
            layer.anchorPoint = CGPoint(x:0,y:0.5); layer.position = CGPoint(x:0,y:1.5)
            let width = CABasicAnimation(keyPath:"bounds.size.width"); width.fromValue = oldWidth; width.toValue = fill.frame.width
            width.duration = 0.8; width.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
            ViewEntrance.add(width,to:layer,key:"harbor-progress")
        }
        for (index,node) in nodes.enumerated() {
            node.frame = NSRect(x:index == 0 ? 0 : max(0,bounds.width-34),y:0,width:34,height:34)
            if index == 0 { node.layer?.shadowPath = CGPath(ellipseIn:node.bounds.insetBy(dx:-5,dy:-5),transform:nil) }
            node.subviews.first?.frame = NSRect(x:8.5,y:8.5,width:17,height:17)
        }
    }
}

private final class ConnectionSpinnerView: StatusPulseView {
    init() { super.init(period:1,reduceMotion:{ ViewEntrance.reduceMotion }) }
    required init?(coder:NSCoder) { nil }
    override func draw(_ dirtyRect:NSRect) { hbIcon("refresh",size:17,tint:.white).draw(in:bounds) }
    override func makeAnimation() -> CAAnimation {
        let spin = CABasicAnimation(keyPath:"transform.rotation.z")
        spin.fromValue = 0; spin.toValue = Double.pi*2; spin.duration = 1
        spin.repeatCount = .infinity; spin.timingFunction = CAMediaTimingFunction(name:.linear)
        return spin
    }
}

/// The whole connecting page scrolls, including failure/retry controls. A hidden
/// log has no layout extent; output height is measured at the available width.
final class SSHConnectionPage: NSScrollView {
    let content = FlippedView()
    let header = NSView()
    let progress = SSHConnectionProgress()
    let logCard = NSView()
    let logLabel = NSTextField(wrappingLabelWithString: "")
    let actions = NSView()
    private(set) var errorCard: NSView?
    private var errorWidth: NSLayoutConstraint?
    private var lines = NSMutableAttributedString()

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("conn-scroll")
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"
        documentView = content
        header.frame = NSRect(x: 0, y: 40, width: 430, height: 38)
        actions.frame = NSRect(x: 0, y: 132, width: 430, height: 32)
        [header, progress, logCard, actions].forEach { content.addSubview($0) }
        logCard.wantsLayer = true; logCard.layer?.hbBg = "subtle"; logCard.layer?.cornerRadius = 10
        logCard.layer?.borderWidth = 1; logCard.layer?.hbBorder = "line"
        logCard.setAccessibilityIdentifier("conn-log-card")
        actions.setAccessibilityIdentifier("conn-actions")
        header.setAccessibilityIdentifier("conn-header")
        logLabel.font = .systemFont(ofSize: 12); logLabel.hbText = "text"
        logLabel.setAccessibilityIdentifier("stage-log")
        logCard.addSubview(logLabel)
    }
    required init?(coder: NSCoder) { nil }

    func append(_ line: String, error: Bool) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 22.8; paragraph.maximumLineHeight = 22.8
        let text = (lines.length > 0 ? "\n" : "") + line
        lines.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .paragraphStyle: paragraph,
            .foregroundColor: error ? Theme.red.color : Theme.text.color,
        ]))
        logLabel.attributedStringValue = lines
        needsLayout = true
    }
    func setLogsHidden(_ hidden: Bool) { logCard.isHidden = hidden; needsLayout = true }
    func showError(_ card: NSView) {
        errorWidth?.isActive = false
        errorCard?.removeFromSuperview(); errorCard = card
        actions.isHidden = false
        content.addSubview(card); needsLayout = true
        let width = card.widthAnchor.constraint(equalToConstant: min(430, max(1, contentSize.width - 36)))
        width.isActive = true; errorWidth = width
    }
    override func layout() {
        super.layout()
        let width = max(1, contentSize.width)
        let column = min(430, max(1, width - 48)), x = (width - column) / 2
        header.frame = NSRect(x:x,y:128,width:column,height:42)
        progress.frame = NSRect(x:x,y:204,width:column,height:34)
        actions.frame = NSRect(x:x,y:256,width:column,height:32)
        var bottom: CGFloat = actions.frame.maxY
        if !logCard.isHidden {
            let textWidth = max(1,column-34)
            let height = lines.length == 0 ? 0 : ceil(lines.boundingRect(with:NSSize(width:textWidth,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
            logCard.frame = NSRect(x:x,y:bottom+26,width:column,height:height+30)
            logLabel.frame = logLabel.frame(forAlignmentRect:NSRect(x:17,y:15,width:textWidth,height:height))
            bottom = logCard.frame.maxY
        }
        if let errorCard {
            errorWidth?.constant = column
            errorCard.setFrameSize(NSSize(width:column,height:errorCard.frame.height)); errorCard.layoutSubtreeIfNeeded()
            errorCard.frame = NSRect(x:x,y:bottom+12,width:column,height:errorCard.fittingSize.height)
            bottom = errorCard.frame.maxY
        }
        content.setFrameSize(NSSize(width: width, height: max(contentSize.height, bottom + 32)))
    }
}
