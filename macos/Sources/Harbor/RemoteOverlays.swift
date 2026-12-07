import AppKit
import HarborKit

/// Retain the same controls when popping out. Long toolbars scroll, rather than
/// compressing actions or rebuilding the connection to fit a new window.
final class RdFloatingToolbar: NSView {
    let scroll = NSScrollView()
    private let material = NSVisualEffectView(), tint = NSView()
    private weak var content: NSView?
    private(set) var visibility = RemoteToolbarVisibility()
    private var pinConfigured = false
    private var hideWork: DispatchWorkItem?, timerRevision: UInt64 = 0
    private var pointerMonitor: Any?, closeObserver: NSObjectProtocol?
    private var rootTracking: NSTrackingArea?
    private weak var trackingRoot: NSView?
    private let notch = PassView()
    private var outgoing: NSView?
    var onHide: (() -> Void)?
    init(content:NSView) {
        self.content = content
        super.init(frame:.zero); wantsLayer = true
        setAccessibilityIdentifier("rd-floating-toolbar")
        layer?.cornerRadius = 12; layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 16; shadow.shadowOffset = NSSize(width:0,height:-12); self.shadow = shadow
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        material.wantsLayer = true; material.layer?.cornerRadius = 12; material.layer?.masksToBounds = true
        tint.wantsLayer = true; tint.layer?.cornerRadius = 12; tint.layer?.backgroundColor = Theme.RGBA(0x0d1426,0.86).color.cgColor
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        content.translatesAutoresizingMaskIntoConstraints = true; scroll.documentView = content
        [material,tint,scroll].forEach { addSubview($0) }
        notch.wantsLayer = true; notch.layer?.cornerRadius = 2
        notch.layer?.backgroundColor = Theme.RGBA(0xe8eefc,0.45).color.cgColor
        notch.setAccessibilityElement(false); notch.setAccessibilityIdentifier("rd-fullscreen-notch")
        notch.layer?.shadowColor = NSColor.black.withAlphaComponent(0.4).cgColor
        notch.layer?.shadowOpacity = 1; notch.layer?.shadowRadius = 3; notch.layer?.shadowOffset = NSSize(width:0,height:-1)
        notch.alphaValue = 0
    }
    required init?(coder:NSCoder) { nil }
    func fit(in available:NSRect, preferredWidth:CGFloat, preferredHeight:CGFloat = 40) {
        let natural = max(1,ceil(preferredWidth)), width = min(natural+2,max(0,available.width-24))
        let height = max(1,preferredHeight)+2
        frame = NSRect(x:available.midX-width/2,y:available.maxY-10-height,width:width,height:height)
        content?.frame = NSRect(x:0,y:0,width:natural,height:height-2)
        layoutNotch(hovered:false,animated:false)
        needsLayout = true; layoutSubtreeIfNeeded()
        var origin = scroll.contentView.bounds.origin
        origin.x = min(max(0,origin.x),max(0,natural-scroll.contentSize.width)); origin.y = 0
        scroll.contentView.scroll(to:origin); scroll.reflectScrolledClipView(scroll.contentView)
    }
    func detachContent() {
        stopMonitoring(); notch.removeFromSuperview(); outgoing?.removeFromSuperview(); outgoing = nil
        scroll.documentView = nil; content = nil; removeFromSuperview()
    }
    deinit { stopMonitoring() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); stopMonitoring()
        guard let window, let root = superview else { notch.removeFromSuperview(); return }
        root.addSubview(notch,positioned:.above,relativeTo:self); layoutNotch(hovered:false,animated:false)
        trackingRoot = root
        let tracking = NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        rootTracking = tracking; root.addTrackingArea(tracking)
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDragged,.rightMouseDragged]) { [weak self] event in
            guard let self,event.window === self.window, let root = self.superview else { return event }
            let point = root.convert(event.locationInWindow,from:nil)
            let y = root.isFlipped ? point.y-root.bounds.minY : root.bounds.maxY-point.y
            self.handlePointer(y:Double(y),overBar:!self.isHidden && self.frame.contains(point))
            return event
        }
        closeObserver = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { [weak self] _ in self?.stopMonitoring() }
    }
    override func mouseExited(with event:NSEvent) { handlePointer(y:.infinity,overBar:false) }
    private func stopMonitoring() {
        hideWork?.cancel(); hideWork = nil; timerRevision &+= 1
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }; pointerMonitor = nil
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }; closeObserver = nil
        if let rootTracking { trackingRoot?.removeTrackingArea(rootTracking) }; rootTracking = nil; trackingRoot = nil
        outgoing?.removeFromSuperview(); outgoing = nil
    }
    func setPinned(_ pinned:Bool) {
        if !pinConfigured {
            pinConfigured = true; visibility = RemoteToolbarVisibility(pinned:pinned)
            applyVisibility(animated:false); return
        }
        guard visibility.pinned != pinned else { return }
        if let window,let root = superview {
            let point = root.convert(window.mouseLocationOutsideOfEventStream,from:nil)
            let y = root.isFlipped ? point.y-root.bounds.minY : root.bounds.maxY-point.y
            _ = visibility.pointer(y:Double(y),overBar:!isHidden && frame.contains(point))
        }
        process(visibility.setPinned(pinned))
    }
    func setLocked(_ locked:Bool) {
        guard visibility.locked != locked else { return }
        process(visibility.setLocked(locked))
    }
    func handlePointer(y:Double,overBar:Bool) { process(visibility.pointer(y:y,overBar:overBar),hovered:y <= 16) }
    private func process(_ effect:RemoteToolbarVisibility.Effect,hovered:Bool = false) {
        hideWork?.cancel(); hideWork = nil; timerRevision &+= 1
        applyVisibility(animated:true); layoutNotch(hovered:hovered,animated:true)
        guard case let .schedule(delay) = effect else { return }
        let revision = timerRevision
        let work = DispatchWorkItem { [weak self] in
            guard let self,self.timerRevision == revision,self.window != nil,self.window?.attachedSheet == nil else { return }
            if self.visibility.hideIfAllowed() { self.applyVisibility(animated:true) }
        }
        hideWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    private func applyVisibility(animated:Bool) {
        let reveal = visibility.revealed || visibility.pinned
        guard isHidden == reveal else { layoutNotch(hovered:false,animated:animated); return }
        outgoing?.removeFromSuperview(); outgoing = nil
        let animate = animated && !ViewEntrance.reduceMotion && window?.isVisible == true
        if !reveal {
            if let root = superview,animate,let snapshot = ViewEntrance.snapshot(of:self,in:root) {
                snapshot.layer?.hbBg = nil; snapshot.layer?.backgroundColor = NSColor.clear.cgColor
                snapshot.autoresizingMask = []; root.addSubview(snapshot,positioned:.above,relativeTo:self)
                outgoing = snapshot; animateVisibility(snapshot,reveal:false)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.24) { [weak self,weak snapshot] in
                    snapshot?.removeFromSuperview(); if self?.outgoing === snapshot { self?.outgoing = nil }
                }
            }
            if let focus = window?.firstResponder as? NSView, focus === self || focus.isDescendant(of:self) { onHide?() }
            isHidden = true
            ViewEntrance.cancel(in:self)
        } else {
            isHidden = false
            if animate { animateVisibility(self,reveal:true) }
        }
        layoutNotch(hovered:false,animated:animate)
    }
    private func animateVisibility(_ view:NSView,reveal:Bool) {
        guard let layer = view.layer else { return }
        let offset = (view.isFlipped ? -1.0 : 1.0)*(bounds.height+18)
        let move = CABasicAnimation(keyPath:"transform.translation.y")
        move.fromValue = reveal ? offset : 0; move.toValue = reveal ? 0 : offset; move.duration = 0.22
        move.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = reveal ? 0 : 1; fade.toValue = reveal ? 1 : 0; fade.duration = 0.18
        fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
        let group = CAAnimationGroup(); group.animations = [move,fade]; group.duration = 0.22
        if !reveal { layer.opacity = 0 }
        ViewEntrance.add(group,to:layer,key:"rd-fullscreen-toolbar-visibility",owner:view)
    }
    private func layoutNotch(hovered:Bool,animated:Bool) {
        guard let root = superview else { return }
        let width:CGFloat = hovered ? 58 : 44
        let rect = NSRect(x:root.bounds.midX-width/2,y:root.isFlipped ? root.bounds.minY+4 : root.bounds.maxY-8,width:width,height:4)
        let alpha:CGFloat = visibility.pinned || visibility.revealed ? 0 : hovered ? 0.9 : 0.55
        let animate = animated && !ViewEntrance.reduceMotion && window?.isVisible == true
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18; context.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1); notch.animator().frame = rect
            }
            if notch.alphaValue != alpha, let layer = notch.layer {
                let opacity = CABasicAnimation(keyPath:"opacity"); opacity.fromValue = layer.presentation()?.opacity ?? Float(notch.alphaValue); opacity.toValue = alpha; opacity.duration = 0.2
                let shift = CABasicAnimation(keyPath:"transform.translation.y")
                let end:CGFloat = alpha > 0 ? 0 : root.isFlipped ? -4 : 4
                shift.fromValue = layer.presentation()?.value(forKeyPath:"transform.translation.y") ?? 0; shift.toValue = end; shift.duration = 0.2
                layer.setValue(end,forKeyPath:"transform.translation.y")
                notch.alphaValue = alpha
                let group = CAAnimationGroup(); group.animations = [opacity,shift]; group.duration = 0.2
                group.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(group,to:layer,key:"rd-fullscreen-notch-opacity",owner:notch)
            }
        } else { notch.frame = rect; notch.alphaValue = alpha }
    }
    override func layout() {
        super.layout(); material.frame = bounds; tint.frame = bounds; scroll.frame = bounds.insetBy(dx:1,dy:1)
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:12,cornerHeight:12,transform:nil)
    }
}

/// The original tab remains a useful return target while its existing
/// framebuffer lives in the independent window. Never imply a new connection.
final class RdPopoutPlaceholder: NSView {
    let titleLabel = vWrappedLabel("",font:.systemFont(ofSize:15,weight:.bold),token:"text")
    let detailLabel = vWrappedLabel("",font:.systemFont(ofSize:12.5),token:"text3",lineHeight:20,alignment:.center)
    let returnButton = HBtn(L("返回窗口内显示"),style:.primary,icon:"shrink")
    init(onReturn:@escaping ()->Void) {
        super.init(frame:.zero)
        wantsLayer=true;layer?.hbBg="rdBg"
        setAccessibilityIdentifier("rd-popout-placeholder")
        let tile=NSView();tile.wantsLayer=true;tile.layer?.cornerRadius=14
        tile.layer?.backgroundColor=Theme.RGBA(0x1a2338).color.cgColor
        tile.layer?.borderWidth=1;tile.layer?.hbBorder="line"
        // The later .e-ico .ic rule overrides both .lg and the tile's color.
        let icon=NSImageView(image:hbIcon("monitor",size:24,tint:Theme.dyn("text2")))
        icon.frame=NSRect(x:17,y:17,width:24,height:24);tile.addSubview(icon)
        let stack=VFlippedStack();stack.orientation = .vertical;stack.alignment = .centerX;stack.spacing=8
        stack.edgeInsets=NSEdgeInsets(top:0,left:0,bottom:60,right:0)
        titleLabel.alignment = .center;titleLabel.hbText=nil;titleLabel.textColor=Theme.RGBA(0xe8eefc).color
        detailLabel.hbText=nil;detailLabel.textColor=Theme.RGBA(0x8b96ad).color
        titleLabel.setAccessibilityIdentifier("rd-popout-title");detailLabel.setAccessibilityIdentifier("rd-popout-detail")
        returnButton.iconSizeOverride=13
        returnButton.setAccessibilityIdentifier("rd-return-to-tab");returnButton.onTap=onReturn
        for view in [tile,titleLabel,detailLabel,returnButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints=false;stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(16,after:tile);stack.setCustomSpacing(16,after:detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints=false;addSubview(stack)
        let preferred=detailLabel.widthAnchor.constraint(equalToConstant:380);preferred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo:centerXAnchor),stack.centerYAnchor.constraint(equalTo:centerYAnchor),
            stack.widthAnchor.constraint(equalTo:widthAnchor,constant:-36),
            tile.widthAnchor.constraint(equalToConstant:58),tile.heightAnchor.constraint(equalToConstant:58),
            titleLabel.widthAnchor.constraint(equalTo:stack.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant:380),preferred,
            returnButton.widthAnchor.constraint(equalToConstant:returnButton.intrinsicContentSize.width+28),
            returnButton.heightAnchor.constraint(equalToConstant:32),
        ])
    }
    required init?(coder:NSCoder) { nil }
    func update(host:String,resolution:String,depth:Int) {
        let heading=String(format:L("%@ 已跳出全屏显示"),host)
        let title=NSMutableAttributedString(attributedString:vSystemText(heading,font:.systemFont(ofSize:15,weight:.bold),
            fallbackFont:NSFont(name:"PingFangSC-Semibold",size:15) ?? .systemFont(ofSize:15,weight:.bold)))
        let headingParagraph=(title.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        headingParagraph.alignment = .center
        title.addAttribute(.paragraphStyle,value:headingParagraph,range:NSRange(location:0,length:title.length))
        titleLabel.attributedStringValue=title
        let detail=String(format:L("当前会话正在独立全屏窗口中运行（%@ · 请求 %d-bit）"),resolution,depth)
        detailLabel.attributedStringValue=vSystemText(detail,font:.systemFont(ofSize:12.5),
            fallbackFont:NSFont(name:"PingFangSC-Regular",size:12.5) ?? .systemFont(ofSize:12.5),lineHeight:20)
        // Retain the centered paragraph when assigning fresh attributed text.
        let text=NSMutableAttributedString(attributedString:detailLabel.attributedStringValue)
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        paragraph.minimumLineHeight=20;paragraph.maximumLineHeight=20
        text.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:text.length))
        detailLabel.attributedStringValue=text
        titleLabel.usesGrayscaleText=true;detailLabel.usesGrayscaleText=true
    }
}
