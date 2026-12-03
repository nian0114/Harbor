import AppKit
import CoreImage
import CoreText
import HarborKit

/// Presentation only: the pointer and docking model never hit this overlay.
final class WorkspaceDragGhost:NSView {
    enum Hint {
        case move, detach, dock(WsModel.Dock), tabMove, tabDock(WsModel.Dock), merge(String,workspace:Bool)
        var text:String {
            switch self {
            case .move:return L("拖到其他分屏调整位置 · 拖到顶部标签栏移出")
            case .detach:return L("松开移出 Workspace 为独立标签页")
            case .dock(.left):return L("停靠到左侧")
            case .dock(.right):return L("停靠到右侧")
            case .dock(.top):return L("停靠到上方")
            case .dock(.bottom):return L("停靠到下方")
            case .dock(.center):return L("交换两个分屏位置")
            case .tabMove,.tabDock(.center):return L("拖到其他终端 Tab 或画面中合并为 Workspace")
            case .tabDock(.left):return L("停靠到左侧组建 Workspace")
            case .tabDock(.right):return L("停靠到右侧组建 Workspace")
            case .tabDock(.top):return L("停靠到上方组建 Workspace")
            case .tabDock(.bottom):return L("停靠到下方组建 Workspace")
            case .merge(let title,workspace:true):return String(format:L("松开加入「%@」"),title)
            case .merge(let title,workspace:false):return String(format:L("松开与「%@」合并为 Workspace"),title)
            }
        }
    }
    static let blurRadius:CGFloat = 8
    private static let systemGraphicsFont:CGFont? = {
        let font = NSFont.systemFont(ofSize:11)
        guard let url = CTFontCopyAttribute(font,kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url:url as CFURL) else { return nil }
        return CGFont(provider)
    }()
    private static let colorSpace = CGColorSpace(name:CGColorSpace.sRGB)!
    private static let imageContext = CIContext(options:[.workingColorSpace:colorSpace,.outputColorSpace:colorSpace])
    let titleLabel = WorkspaceChromeLabel(labelWithString:"")
    let hintLabel = WorkspaceChromeLabel(labelWithString:"")
    let icon = NSImageView()
    let surface = NSView()
    private let backdrop = CALayer(), tint = CALayer()
    private var backdropTimer:Timer?
    private var pointer:NSPoint?
    private(set) var backdropScale:CGFloat = 1
    var backdropImage:CGImage? { backdrop.contents as! CGImage? }
    override var isFlipped:Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame);wantsLayer = true
        layer?.zPosition = 210;layer?.masksToBounds = false
        if #available(macOS 14, *) { clipsToBounds = false }
        setAccessibilityIdentifier("workspace-drag-ghost");setAccessibilityElement(false)
        surface.wantsLayer = true;surface.layer?.cornerRadius = 10;surface.layer?.masksToBounds = true
        backdrop.contentsGravity = .resize;surface.layer?.addSublayer(backdrop);surface.layer?.addSublayer(tint)
        addSubview(surface)
        titleLabel.font = Self.contentFont(size:12.5,weight:.semibold)
        hintLabel.font = Self.contentFont(size:11,weight:.regular)
        titleLabel.explicitFallbackFont = NSFont(name:"PingFangSC-Semibold",size:12.5)
        hintLabel.explicitFallbackFont = NSFont(name:"PingFangSC-Regular",size:11)
        for label in [titleLabel,hintLabel] {
            label.usesGrayscaleAntialiasing = true;label.setAccessibilityElement(false);surface.addSubview(label)
        }
        surface.addSubview(icon)
        vApplyPopupShadow(self,radius:10)
        layer?.hbBgResolver = { [weak self] in self?.updateColors();return NSColor.clear.cgColor }
        updateColors()
    }
    required init?(coder:NSCoder) { nil }
    deinit { backdropTimer?.invalidate() }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    private static func contentFont(size:CGFloat,weight:NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize:size)
        let variation = [NSNumber(value:0x77676874):weight == .semibold ? 600 : 400]
        // AppKit's UI font hides some Latin punctuation from its cmap. The
        // browser uses the full system face: load that same descriptor's font,
        // so a middle dot stays in SF instead of a wider CJK symbol fallback.
        if let graphics = systemGraphicsFont {
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute:variation] as CFDictionary)
            return CTFontCreateWithGraphicsFont(graphics,size,nil,descriptor) as NSFont
        }
        let descriptor = font.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue:kCTFontVariationAttribute as String):variation])
        return NSFont(descriptor:descriptor,size:size) ?? .systemFont(ofSize:size,weight:weight)
    }
    static func borderWidth(scale:CGFloat) -> CGFloat { let scale = max(1,scale);return floor(1.5*scale)/scale }
    private var borderWidth:CGFloat { Self.borderWidth(scale:window?.backingScaleFactor ?? 1) }
    private func updateColors() {
        CATransaction.begin();CATransaction.setDisableActions(true)
        tint.backgroundColor = Theme.card.withAlpha(0.94).color.cgColor
        surface.layer?.borderColor = Theme.blue.color.cgColor
        titleLabel.textColor = Theme.c("text").color;hintLabel.textColor = Theme.c("accent-text").color
        icon.image = hbIcon("cols",size:13,tint:Theme.c("text").color)
        CATransaction.commit()
    }
    func setContent(title:String,hint:Hint) {
        let text = hint.text
        guard titleLabel.stringValue != title || hintLabel.stringValue != text else { return }
        titleLabel.stringValue = title;hintLabel.stringValue = text
        fit()
    }
    private func fit() {
        for label in [titleLabel,hintLabel] { label.fontMetricScale = max(1,window?.backingScaleFactor ?? 1) }
        let chromeWidth = 2*(borderWidth+13)+13+9
        let naturalWidth = max(titleLabel.naturalWidth,hintLabel.naturalWidth)
        let minimum = max(titleLabel.minimumContentWidth,hintLabel.minimumContentWidth)
        let available = pointer.flatMap { point in superview.map { $0.bounds.maxX-point.x-12-chromeWidth } } ?? naturalWidth
        let textWidth = max(minimum,min(naturalWidth,available))
        titleLabel.wrappingWidth = textWidth;hintLabel.wrappingWidth = textWidth
        let textHeight = titleLabel.intrinsicContentSize.height+1+hintLabel.intrinsicContentSize.height
        CATransaction.begin();CATransaction.setDisableActions(true)
        frame.size = NSSize(width:chromeWidth+textWidth,height:2*(borderWidth+8)+max(13,textHeight))
        if let pointer,let superview { position(at:pointer,in:superview) }
        needsLayout = true;layoutSubtreeIfNeeded()
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        surface.frame = bounds;surface.layer?.borderWidth = borderWidth
        backdrop.frame = surface.bounds;tint.frame = surface.bounds
        let x = borderWidth+13,textX = x+13+9
        let titleHeight = titleLabel.intrinsicContentSize.height,hintHeight = hintLabel.intrinsicContentSize.height
        let textHeight = titleHeight+1+hintHeight,top = (bounds.height-textHeight)/2
        // Surface is unflipped: translate the CSS top offsets explicitly.
        icon.frame = NSRect(x:x,y:(bounds.height-13)/2,width:13,height:13)
        titleLabel.frame = NSRect(x:textX,y:bounds.height-top-titleHeight,width:max(0,bounds.width-textX-x),height:titleHeight)
        hintLabel.frame = NSRect(x:textX,y:bounds.height-top-textHeight,width:titleLabel.frame.width,height:hintHeight)
        vUpdatePopupShadow(self,radius:10)
        CATransaction.commit()
    }
    private func position(at point:NSPoint,in root:NSView) {
        frame.origin = NSPoint(x:point.x+12,y:root.isFlipped ? point.y-16 : point.y+16-frame.height)
    }
    func present(in root:NSView,at point:NSPoint) {
        CATransaction.begin();CATransaction.setDisableActions(true)
        if superview !== root { removeFromSuperview();root.addSubview(self,positioned:.above,relativeTo:nil) }
        pointer = point;fit()
        CATransaction.commit()
        refreshBackdrop()
        if backdropTimer == nil,window?.isVisible == true,!isHiddenOrHasHiddenAncestor {
            let timer = Timer(timeInterval:1.0/30,repeats:true) { [weak self] _ in
                guard let self else { return }
                guard self.window?.isVisible == true,!self.isHiddenOrHasHiddenAncestor else { self.stopBackdrop();return }
                self.refreshBackdrop()
            }
            backdropTimer = timer;RunLoop.main.add(timer,forMode:.common)
        }
    }
    /// Capture just the local backdrop, excluding this ghost and its shadow.
    /// Expand by3 sigma before filtering; Retina changes pixels, not CSS radius.
    private func refreshBackdrop() {
        guard let root = superview,!frame.intersection(root.bounds).isEmpty else { backdrop.contents = nil;return }
        let capture = frame.insetBy(dx:-3*Self.blurRadius,dy:-3*Self.blurRadius).integral.intersection(root.bounds)
        guard !capture.isEmpty,let rep = root.bitmapImageRepForCachingDisplay(in:capture)?.retagging(with:.sRGB) else { return }
        CATransaction.begin();CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let hidden = isHidden;isHidden = true
        root.cacheDisplay(in:capture,to:rep);isHidden = hidden
        guard let image = rep.cgImage else { return }
        let scale = CGFloat(rep.pixelsWide)/capture.width
        let crop = CGRect(x:(frame.minX-capture.minX)*scale,
            y:(root.isFlipped ? capture.maxY-frame.maxY : frame.minY-capture.minY)*scale,
            width:frame.width*scale,height:frame.height*scale)
        guard let blurred = Self.blurredBackdrop(image,scale:scale,crop:crop) else { return }
        backdropScale = scale;backdrop.contentsScale = scale;backdrop.contents = blurred
    }
    static func blurredBackdrop(_ image:CGImage,scale:CGFloat,crop:CGRect) -> CGImage? {
        let input = CIImage(cgImage:image).clampedToExtent()
        let output = input.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:blurRadius*scale]).cropped(to:crop)
        return imageContext.createCGImage(output,from:crop,format:.RGBA8,colorSpace:colorSpace)
    }
    private func stopBackdrop() {
        backdropTimer?.invalidate();backdropTimer = nil;backdrop.contents = nil
    }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { stopBackdrop();pointer = nil }
        super.viewWillMove(toSuperview:newSuperview)
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties();fit();refreshBackdrop() }
}
