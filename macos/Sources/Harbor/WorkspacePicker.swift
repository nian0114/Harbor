import AppKit
import CoreText
import HarborKit

/// An empty split is a choice, never an implicit second connection.
final class WorkspacePickerTab: TermTab {
    private let picker = WorkspaceHostPicker()
    override var wsIconName: String { "plus" }
    override var wsHeadTitle: String { L("新建分屏 · 选择主机") }
    init() {
        super.init(title:L("新建分屏 · 选择主机"),view:picker)
        picker.choose = { [weak self] id in
            guard let self, let workspace = self.wsLeaf,
                  let window = workspace.view.window as? MainWindow else { return }
            let leaf: TermTab
            if id == "local" { leaf = TermTab.local(rows:24,cols:80) }
            else {
                let store = HostStore(); store.reload()
                guard let host = store.hosts.first(where: { $0.id == id && HostRoutes.isSSH($0) }),
                      HostRoutes.validate([id],targetID:nil,hosts:store.hosts) == nil else {
                    picker.reload(); return
                }
                leaf = SSHTab(hostId:id,quickTarget:nil,window:window,title:host.label)
            }
            workspace.replacePicker(self,with:leaf)
        }
    }
    override func startSession() {}
    override func wsClone() -> TermTab? { nil }
    func applyTheme(_ theme:TermTheme) { picker.applyTheme(theme) }
}

/// Read-only native text retains accessibility while using the shaped line box
/// for both positioning and drawing, including CJK fallback metrics.
private final class WorkspacePickerLabel: NSTextField {
    private var line: CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string:stringValue,attributes:[
            .font:font ?? NSFont.systemFont(ofSize:12.5), .foregroundColor:textColor ?? NSColor.labelColor]))
    }
    private var metrics: (ascent:CGFloat,descent:CGFloat) {
        let value = line
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(value,&ascent,&descent,nil)
        ascent = ascent.rounded(); descent = descent.rounded()
        for run in CTLineGetGlyphRuns(value) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName] else { continue }
            let shaped = font as! CTFont, units = CGFloat(CTFontGetUnitsPerEm(shaped))
            guard units > 0, let table = CTFontCopyTable(shaped,CTFontTableTag(kCTFontTableOS2),[]) else { continue }
            let bytes = table as Data
            guard bytes.count >= 78 else { continue }
            func metric(_ offset:Int) -> CGFloat {
                (CGFloat(Int(bytes[offset]) << 8 | Int(bytes[offset+1])) * CTFontGetSize(shaped) / units).rounded()
            }
            ascent = max(ascent,metric(74)); descent = max(descent,metric(76))
        }
        return (ascent,descent)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var intrinsicContentSize: NSSize {
        let box = metrics
        return NSSize(width:ceil(CTLineGetTypographicBounds(line,nil,nil,nil)),height:box.ascent+box.descent)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        var value = line
        if CTLineGetTypographicBounds(value,nil,nil,nil) > bounds.width {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:[
                .font:font ?? NSFont.systemFont(ofSize:12.5), .foregroundColor:textColor ?? NSColor.labelColor]))
            value = CTLineCreateTruncatedLine(value,bounds.width,.end,token) ?? token
        }
        let box = metrics, width = CGFloat(CTLineGetTypographicBounds(value,nil,nil,nil))
        context.saveGState()
        if isFlipped { context.translateBy(x:0,y:bounds.height); context.scaleBy(x:1,y:-1) }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x:alignment == .center ? max(0,(bounds.width-width)/2) : 0,
            y:(bounds.height-box.ascent-box.descent)/2+box.descent)
        CTLineDraw(value,context); context.restoreGState()
    }
}

/// A normal NSButton keeps keyboard and accessibility activation. Decorative
/// children pass mouse events to the row, including when clicking either label.
private final class WorkspaceChoiceContent: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

private final class WorkspacePickerChoice: NSButton {
    private let content = WorkspaceChoiceContent(), tile = NSView(), glyphView = NSImageView()
    private let nameLabel = WorkspacePickerLabel(labelWithString:"")
    private let subtitleLabel = WorkspacePickerLabel(labelWithString:"")
    private var theme = TermTheme.for("harbor"), hovering = false
    private lazy var colorMotion = ControlColorMotion(in:self,duration:0.14)
    override var isFlipped: Bool { true }
    init(id:String,name:String,subtitle:String,os:String) {
        super.init(frame:.zero)
        title = ""; isBordered = false; wantsLayer = true; focusRingType = .exterior
        identifier = .init(id); setAccessibilityIdentifier("pane-pick-"+id)
        nameLabel.font = NSFont(name:"Arial-BoldMT",size:12.5) ?? .systemFont(ofSize:12.5,weight:.semibold)
        subtitleLabel.font = NSFont(name:"ArialMT",size:11) ?? .systemFont(ofSize:11)
        tile.wantsLayer = true; tile.layer?.cornerRadius = 6; tile.setAccessibilityIdentifier("pane-pick-icon")
        tile.addSubview(glyphView)
        [tile,nameLabel,subtitleLabel].forEach { content.addSubview($0) }; addSubview(content)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        layer?.hbBgResolver = { [weak self] in self?.refresh(animated:false); return NSColor.clear.cgColor }
        update(name:name,subtitle:subtitle,os:os)
    }
    required init?(coder:NSCoder) { nil }
    func update(name:String,subtitle:String,os:String) {
        nameLabel.stringValue = name; subtitleLabel.stringValue = subtitle
        nameLabel.toolTip = name; subtitleLabel.toolTip = subtitle
        let style = osTile(os)
        tile.layer?.backgroundColor = style.bg.color.cgColor
        glyphView.image = hbIcon(style.icon,size:20,tint:.white)
        setAccessibilityLabel(name+" · "+subtitle)
        invalidateIntrinsicContentSize(); needsLayout = true
        applyTheme(theme)
    }
    func applyTheme(_ value:TermTheme) {
        theme = value; nameLabel.textColor = value.fg.color; subtitleLabel.textColor = value.muted.color
        refresh(animated:false)
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width:320,height:max(24,nameLabel.intrinsicContentSize.height+subtitleLabel.intrinsicContentSize.height)+18)
    }
    override func layout() {
        super.layout(); content.frame = bounds
        tile.frame = NSRect(x:12,y:bounds.midY-12,width:24,height:24); glyphView.frame = NSRect(x:2,y:2,width:20,height:20)
        let nameHeight = nameLabel.intrinsicContentSize.height, subHeight = subtitleLabel.intrinsicContentSize.height
        let top = (bounds.height-nameHeight-subHeight)/2, width = max(0,bounds.width-58)
        nameLabel.frame = NSRect(x:46,y:top,width:width,height:nameHeight)
        subtitleLabel.frame = NSRect(x:46,y:top+nameHeight,width:width,height:subHeight)
    }
    private func refresh(animated:Bool) {
        colorMotion.set([hovering ? theme.line.color : theme.bar.color,hovering ? Theme.blue.color : theme.border.color],animated:animated)
        let target: CGFloat = hovering ? (isFlipped ? -1 : 1) : 0
        let prior = (layer?.presentation() ?? layer)?.value(forKeyPath:"transform.translation.y")
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.setValue(target,forKeyPath:"transform.translation.y"); CATransaction.commit()
        if animated, window?.isVisible == true, !ViewEntrance.reduceMotion {
            let motion = CABasicAnimation(keyPath:"transform.translation.y"); motion.fromValue = prior; motion.toValue = target
            motion.duration = 0.14; motion.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(motion,to:layer!,key:"workspace-picker-hover",owner:self)
        } else { layer?.removeAnimation(forKey:"workspace-picker-hover") }
        needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        let colors = colorMotion.colors
        guard colors.count == 2 else { return }
        let path = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:7.5,yRadius:7.5)
        colors[0].setFill(); path.fill(); colors[1].setStroke(); path.lineWidth = 1; path.stroke()
    }
    override func drawFocusRingMask() { NSBezierPath(roundedRect:bounds,xRadius:8,yRadius:8).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func mouseEntered(with event:NSEvent) { guard isEnabled else { return }; hovering = true; refresh(animated:true) }
    override func mouseExited(with event:NSEvent) { hovering = false; refresh(animated:true) }
    override var isEnabled: Bool { didSet { if !isEnabled { hovering = false }; refresh(animated:false) } }
    override func viewDidHide() { super.viewDidHide(); hovering = false; refresh(animated:false) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { hovering = false; refresh(animated:false) } }
}

private final class WorkspaceHostPicker: NSView {
    var choose: ((String) -> Void)?
    private let titleLabel = WorkspacePickerLabel(labelWithString:L("选择要连接到此分屏的主机"))
    private let scroll = NSScrollView(), document = FlippedView()
    private var buttons: [WorkspacePickerChoice] = []
    private var observer: NSObjectProtocol?
    private var theme = TermTheme.for("harbor")
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        setAccessibilityIdentifier("pane-host-picker")
        titleLabel.font = .systemFont(ofSize:12.5,weight:.semibold); titleLabel.alignment = .center
        addSubview(scroll); document.addSubview(titleLabel)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay; scroll.documentView = document
        observer = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] _ in self?.reload() }
        reload(); applyTheme(theme)
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    func reload() {
        let store = HostStore(); store.reload()
        let targets = [("local","Local · "+HostPresentation.localShellName(),L("本机终端"),"local")] + store.hosts.filter {
            HostRoutes.isSSH($0) && HostRoutes.validate([$0.id],targetID:nil,hosts:store.hosts) == nil
        }.map { ($0.id,$0.label,"ssh · "+($0.user.isEmpty ? L("连接时输入") : $0.user),$0.os) }
        var retained = Dictionary(uniqueKeysWithValues:buttons.map { ($0.identifier!.rawValue,$0) })
        buttons = targets.map { id,name,subtitle,os in
            let button = retained.removeValue(forKey:id) ?? WorkspacePickerChoice(id:id,name:name,subtitle:subtitle,os:os)
            button.update(name:name,subtitle:subtitle,os:os); button.target = self; button.action = #selector(pick(_:))
            if button.superview == nil { document.addSubview(button) }
            button.applyTheme(theme); return button
        }
        retained.values.forEach { $0.removeFromSuperview() }
        needsLayout = true
    }
    func applyTheme(_ value:TermTheme) {
        theme = value; layer?.backgroundColor = value.bg.color.cgColor; titleLabel.textColor = value.title.color
        buttons.forEach { $0.applyTheme(value) }
    }
    override func layout() {
        super.layout()
        scroll.frame = bounds.insetBy(dx:min(18,bounds.width/2),dy:min(18,bounds.height/2)); scroll.tile()
        let available = scroll.contentSize, width = max(0,min(320,available.width))
        let titleHeight = titleLabel.intrinsicContentSize.height
        let rowsHeight = buttons.reduce(CGFloat(0)) { $0+$1.intrinsicContentSize.height } + CGFloat(max(0,buttons.count-1))*6
        let groupHeight = titleHeight+12+rowsHeight, height = max(available.height,groupHeight)
        document.frame = NSRect(x:0,y:0,width:available.width,height:height)
        let top = max(0,(height-groupHeight)/2)
        titleLabel.frame = NSRect(x:0,y:top,width:available.width,height:titleHeight)
        var y = top+titleHeight+12
        for button in buttons {
            button.frame = NSRect(x:(available.width-width)/2,y:y,width:width,height:button.intrinsicContentSize.height)
            y = button.frame.maxY+6
        }
    }
    @objc private func pick(_ sender:NSButton) { if let id=sender.identifier?.rawValue { choose?(id) } }
}
