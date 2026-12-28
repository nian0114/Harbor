import AppKit
import CHarbor
import HarborKit
import QuartzCore

/// The framebuffer may stop producing events while disconnected. Fit it after
/// the viewport's final layout, rather than waiting for another remote frame.
final class RdViewportScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    override func layout() { super.layout(); onLayout?() }
}

/// Keep only the newest framebuffer damage until AppKit's next display pass.
/// Metal samples immutable in-flight BGRX textures; Core Animation/Core Graphics
/// remain available on systems without a Metal device and for bitmap rendering.
class RdCanvasView: ScopedToolTipView {
    /// 借用（page 拥有；detach 后置 nil）
    weak var sess: RdSession? {
        didSet { if oldValue !== sess { needFull = true } }
    }
    private(set) var fbW = 0, fbH = 0
    private var ctx: CGContext?
    private var buf: UnsafeMutableRawPointer?
    private var bufSize = 0
    private(set) var imageLayer: CALayer?
    private var metalRenderer: TerminalMetalRenderer?
    var renderBackend: String { metalRenderer == nil ? "Core Animation image" : "Metal framebuffer" }
    private var pendingFrame = false
    private var pendingDamage = NSRect.null
    private var imageChanged = true
    private(set) var frameNotifications: UInt64 = 0
    private(set) var frameCopies: UInt64 = 0
    private(set) var copiedBytes: UInt64 = 0
    var orig = false { didSet { needsDisplay = true } }
    var framebufferScale:Double = 1 { didSet { if oldValue != framebufferScale { needsDisplay = true } } }
    var frameCornerRadius: CGFloat = 8 { didSet { if frameCornerRadius != oldValue { needsDisplay = true } } }
    /// 远端光标（CURSOR 事件生成）
    var remoteCursor: NSCursor? {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    /// 断线时保留最后一帧（dim 层由 page 盖在上面）
    var onInput: ((RdInput) -> Void)?
    /// 光标进入/位置更新（剪贴板补偿 + scroll 用）
    var onMove: ((NSPoint) -> Void)?
    var onPresentationChange: (() -> Void)?
    var onBackingScaleChange:(()->Void)?
    var onModifiersChanged: ((NSEvent.ModifierFlags) -> Void)?
    var onEscape: (() -> Bool)?
    var onFilesHover: (() -> Bool)?
    var vncDropZone: ((URL) -> FileDropZone)?
    private var dropPreview: FileDropPreview?
    var onFilesDrop: (([URL])->Bool)?
    private var localEscape = false
    private var lastPos = NSPoint.zero
    private var havePos = false

    enum RdInput {
        case pointer(x: Int, y: Int, mask: UInt32)
        case wheel(x: Int, y: Int, mask: UInt32, count: Int)
        case key(keysym: UInt32, kc: UInt32, down: Bool)
        case releaseAll
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    override convenience init(frame: NSRect) {
        self.init(frame:frame,composited:true)
    }
    init(frame:NSRect,composited:Bool,metal:Bool = true) {
        super.init(frame: frame)
        if composited {
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            let renderer = metal ? TerminalMetalRenderer() : nil
            metalRenderer = renderer
            let image: CALayer
            if let renderer { let gpu = CAMetalLayer(); renderer.configure(gpu); image = gpu }
            else { image = CALayer() }
            image.contentsGravity = .resize
            image.minificationFilter = .linear; image.magnificationFilter = .linear
            image.masksToBounds = true
            image.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(image)
            imageLayer = image
        }
        registerForDraggedTypes([.fileURL])
        focusRingType = .none
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("远程桌面"))
        setAccessibilityHelp(L("点击桌面后可直接键入命令"))
        toolTip = L("点击桌面后可直接键入命令")
        setAccessibilityIdentifier("remote-desktop-input")
    }
    required init?(coder: NSCoder) { nil }
    var focusRingVisible: Bool { window?.firstResponder === self }
    override func isAccessibilityFocused() -> Bool { focusRingVisible }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { window?.makeFirstResponder(self) }
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        needsDisplay = true
        onPresentationChange?()
        return accepted
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
        onPresentationChange?()
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { endFileDrag() }; needsDisplay = true; onBackingScaleChange?() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true; onBackingScaleChange?() }

    /// 当前绘制矩形（几何同源 RdKit）。
    func drawRect() -> (x: Double, y: Double, w: Double, h: Double) {
        RdKit.drawRect(availW: Double(bounds.width),
                       availH: Double(bounds.height),
                       fbW: fbW, fbH: fbH, orig: orig,backingScale:framebufferScale)
    }
    /// 控件点 → fb 点（letterbox 外 nil）
    func fbPoint(_ p: NSPoint) -> (Int, Int)? {
        guard let m = RdKit.mapPoint(x: Double(p.x), y: Double(p.y),
                                     rect: drawRect(),
                                     fbW: fbW, fbH: fbH)
        else { return nil }
        return (Int(m.fx), Int(m.fy))
    }

    /// Network events only mark damage. Copying each individual rectangle here
    /// can starve the UI while a server keeps producing updates.
    private var needFull = true
    func frame(damaged r: NSRect?) {
        frameNotifications += 1
        pendingFrame = true
        if let r, !r.isNull, !r.isInfinite {
            pendingDamage = pendingDamage.union(r)
        } else { needFull = true }
        needsDisplay = true
    }
    private func copyPendingFrame() {
        guard pendingFrame, let session = sess, let f = session.lockFb() else { return }
        defer { session.unlockFb() }
        if f.w != fbW || f.h != fbH { allocBuf(w: f.w, h: f.h) }
        if let buf {
            let full = NSRect(x:0,y:0,width:fbW,height:fbH)
            let damage = needFull ? full : pendingDamage.intersection(full).integral
            needFull = false
            if !damage.isNull, damage.width > 0, damage.height > 0 {
                let x = Int(damage.minX), y = Int(damage.minY)
                let width = Int(damage.width), height = Int(damage.height)
                for row in y..<(y+height) {
                    memcpy(buf + row*fbW*4 + x*4, f.px + row*f.stride + x*4, width*4)
                }
                frameCopies += 1; copiedBytes += UInt64(width*height*4)
                imageChanged = true
            }
            pendingFrame = false; pendingDamage = .null
        }
    }
    /// 远端尺寸变化。
    func setSize(_ w: Int, _ h: Int) {
        if w != fbW || h != fbH { allocBuf(w: w, h: h) }
        needsDisplay = true
        onPresentationChange?()
    }
    func detach() {
        endFileDrag(); sess = nil
        pendingFrame = false; pendingDamage = .null
    }
    private func allocBuf(w: Int, h: Int) {
        fbW = w; fbH = h
        if let b = buf { free(b) ; buf = nil }
        ctx = nil
        guard w > 0, h > 0 else { return }
        bufSize = w * h * 4
        buf = malloc(bufSize)
        guard let buf else { return }
        memset(buf, 0, bufSize)
        needFull = true
        imageChanged = true
        if imageLayer == nil { createBitmapContext() }
    }
    private func createBitmapContext() {
        guard let buf, fbW > 0, fbH > 0 else { return }
        ctx = CGContext(data: buf, width: fbW, height: fbH, bitsPerComponent: 8,
                        bytesPerRow: fbW * 4, space: CGColorSpace(name:
                            CGColorSpace.sRGB)!, bitmapInfo: RdKit.fbBitmapInfo)
    }
    override var wantsUpdateLayer: Bool { imageLayer != nil }
    override func updateLayer() {
        copyPendingFrame()
        guard let imageLayer else { return }
        let r = drawRect()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.frame = NSRect(x:r.x,y:r.y,width:r.w,height:r.h)
        imageLayer.contentsScale = window?.backingScaleFactor ?? 1
        imageLayer.cornerRadius = frameCornerRadius
        if let renderer = metalRenderer, let gpu = imageLayer as? CAMetalLayer, let buf, fbW > 0, fbH > 0 {
            if window != nil, !isHiddenOrHasHiddenAncestor {
                if renderer.drawFramebuffer(buf,width:fbW,height:fbH,size:imageLayer.bounds.size,scale:window?.backingScaleFactor ?? 1,layer:gpu) { imageChanged = false }
                else { needsDisplay = true }
            }
        } else if imageChanged, let buf, fbW > 0, fbH > 0 {
            // An immutable snapshot is essential: the compositor can still be
            // reading the previous image when the next remote update arrives.
            // Scale through Core Animation instead of CPU-rasterizing a second
            // bitmap at the window's (possibly Retina) resolution.
            let data = Data(bytes:buf,count:bufSize) as CFData
            if let provider = CGDataProvider(data:data),
               let image = CGImage(width:fbW,height:fbH,bitsPerComponent:8,bitsPerPixel:32,
                                   bytesPerRow:fbW*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                   bitmapInfo:CGBitmapInfo(rawValue:RdKit.fbBitmapInfo),
                                   provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) {
                imageLayer.contents = image
                imageChanged = false
            }
        }
        CATransaction.commit()
    }

    override func draw(_ dirty: NSRect) {
        if imageLayer != nil { updateLayer(); return }
        copyPendingFrame()
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let r = drawRect()
        guard r.w > 0, r.h > 0 else { return }
        let frame = NSRect(x: r.x, y: r.y, width: r.w, height: r.h)
        // Only the actual remote image is clipped. A sibling surface owns the
        // outer shadow and focus spread, beyond the scroll view's clip bounds.
        c.saveGState()
        defer { c.restoreGState() }
        NSBezierPath(roundedRect: frame, xRadius: frameCornerRadius, yRadius: frameCornerRadius).addClip()
        NSColor.black.setFill(); frame.fill()
        guard let img = ctx?.makeImage() else { return }
        c.interpolationQuality = .medium
        /* isFlipped 上下文里 CGImage 会再翻一次——手动翻回（core fb
         * 是顶行在前的 BGRX）。 */
        c.saveGState()
        c.translateBy(x: CGFloat(r.x), y: CGFloat(r.y + r.h))
        c.scaleBy(x: 1, y: -1)
        c.draw(img, in: NSRect(x: 0, y: 0, width: r.w, height: r.h))
        c.restoreGState()
    }

    // ---------- 输入 ----------
    private func emit(_ i: RdInput) { onInput?(i) }
    private func pt(_ e: NSEvent) -> (Int, Int)? {
        fbPoint(convert(e.locationInWindow, from: nil))
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        lastPos = p; havePos = true
        if let (x, y) = pt(e) { emit(.pointer(x: x, y: y, mask: btnMask)) }
    }
    override func mouseEntered(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        lastPos = p; havePos = true
        onMove?(p)
    }
    override func mouseExited(with e: NSEvent) { havePos = false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited,
                      .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
    }
    private var btnMask: UInt32 = 0
    var hasPressedPointerButtons: Bool { btnMask != 0 }
    private var lastPressedPoint: (Int, Int)?
    private func press(_ e: NSEvent, bit: UInt32) {
        guard let point = pt(e) else { return }
        window?.makeFirstResponder(self)
        btnMask |= bit
        lastPressedPoint = point
        emit(.pointer(x: point.0, y: point.1, mask: btnMask))
    }
    private func release(_ e: NSEvent, bit: UInt32) {
        guard btnMask & bit != 0 else { return }
        btnMask &= ~bit
        guard let point = pt(e) ?? lastPressedPoint else { return }
        lastPressedPoint = btnMask == 0 ? nil : point
        emit(.pointer(x: point.0, y: point.1, mask: btnMask))
    }
    override func mouseDown(with e: NSEvent) { press(e, bit: 1) }
    override func mouseUp(with e: NSEvent) { release(e, bit: 1) }
    override func rightMouseDown(with e: NSEvent) { press(e, bit: 4) }
    override func rightMouseUp(with e: NSEvent) { release(e, bit: 4) }
    override func otherMouseDown(with e: NSEvent) {
        press(e, bit: RdKit.buttonBit(e.buttonNumber))
    }
    override func otherMouseUp(with e: NSEvent) {
        release(e, bit: RdKit.buttonBit(e.buttonNumber))
    }
    private func drag(_ e: NSEvent) {
        guard btnMask != 0, let point = pt(e) else { return }
        lastPressedPoint = point
        emit(.pointer(x: point.0, y: point.1, mask: btnMask))
    }
    override func mouseDragged(with e: NSEvent) { drag(e) }
    override func rightMouseDragged(with e: NSEvent) { drag(e) }
    override func otherMouseDragged(with e: NSEvent) { drag(e) }

    private var accY = 0.0, accX = 0.0
    override func scrollWheel(with e: NSEvent) {
        guard havePos, let (x, y) = fbPoint(lastPos) else { return }
        /* 精确滚动（触控板）：像素增量聚合成行；滚轮鼠标：delta 即行数 */
        let u: Double = e.hasPreciseScrollingDeltas ? 16 : 1
        let sy = RdKit.scrollSteps(acc: accY, delta: Double(e.deltaY),
                                   unit: u)
        accY = sy.rest
        if sy.steps != 0 {
            /* AppKit deltaY>0 = 向上 → bit3（linux 同语义） */
            emit(.wheel(x: x, y: y,
                        mask: btnMask | RdKit.wheelMask(dy: sy.steps),
                        count: abs(sy.steps)))
        }
        let sx = RdKit.scrollSteps(acc: accX, delta: Double(e.deltaX),
                                   unit: u)
        accX = sx.rest
        if sx.steps != 0 {
            emit(.wheel(x: x, y: y,
                        mask: btnMask | RdKit.hwheelMask(dx: -sx.steps),
                        count: abs(sx.steps)))
        }
    }

    /// 透传开关（页面设置）：⌘ 组合键发远端而非被本地菜单吃掉的部分；
    /// ⌘ 本身总是映射为 Super（linux passthrough）。
    var passthrough = false {
        willSet { if newValue != passthrough { releasePressedInput() } }
    }
    private var modsDown = NSEvent.ModifierFlags()
    /// 按下中的 keyCode → keysym（linux keys 表：up 必须复用
    /// down 时的 keyval——Shift 中途松开不改 keysym，防卡键）。
    private var downSyms: [UInt16: UInt32] = [:]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // AppKit asks for menu equivalents before delivering keyDown. Claim
        // them only for the focused remote canvas, so Cmd-T/Cmd-K cannot also
        // run Harbor actions while passthrough is enabled.
        guard passthrough,event.type == .keyDown,
              let window,window.firstResponder === self,window.attachedSheet == nil,
              event.windowNumber == window.windowNumber else { return super.performKeyEquivalent(with:event) }
        keyDown(with:event)
        return true
    }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53, e.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty, onEscape?() == true {
            localEscape = true; return
        }
        /* passthrough 关：⌘ 组合留给 macOS 菜单（不吃掉） */
        if !passthrough && e.modifierFlags.contains(.command) {
            super.keyDown(with: e); return
        }
        let sym = keysym(e)
        if !e.isARepeat { downSyms[e.keyCode] = sym }
        emit(.key(keysym: sym, kc:
                 RdKit.keyInfo(e.keyCode)?.x11kc ?? 0, down: true))
    }
    override func keyUp(with e: NSEvent) {
        if e.keyCode == 53, localEscape { localEscape = false; return }
        if !passthrough && e.modifierFlags.contains(.command) {
            super.keyUp(with: e); return
        }
        let sym = downSyms.removeValue(forKey: e.keyCode)
            ?? keysym(e)
        emit(.key(keysym: sym, kc:
                 RdKit.keyInfo(e.keyCode)?.x11kc ?? 0, down: false))
    }
    /// 事件 → keysym：取产生字符（含 Shift），控制码退化为未修饰
    /// 小写字符（linux：GDK keyval 即此值）。
    private func keysym(_ e: NSEvent) -> UInt32 {
        func ks(_ s: String?) -> UInt32 {
            guard let u = s?.unicodeScalars.first else { return 0 }
            return RdKit.charKeysym(u.value)
        }
        if let k = RdKit.keyInfo(e.keyCode), k.keysym != 0 {
            return k.keysym
        }
        var sym = ks(e.characters)
        if sym == 0 {
            sym = ks(e.charactersIgnoringModifiers?.lowercased())
        }
        return sym
    }
    override func flagsChanged(with e: NSEvent) {
        /* 修饰键按下/抬起：发对应 keysym + x11kc；
         * ⌘ 仅在透传时发（否则 macOS 本地使用）。 */
        let f = e.modifierFlags
        onModifiersChanged?(f)
        let isCmd = e.keyCode == 0x37 || e.keyCode == 0x36
        if isCmd && !passthrough {
            modsDown = f.intersection([.shift, .control, .option,
                                       .command, .capsLock])
            return          // ⌘ 留给 macOS（快捷键透传关闭时）
        }
        func mod(_ flag: NSEvent.ModifierFlags, _ k: RdKit.KeyInfo) {
            let was = modsDown.contains(flag), now = f.contains(flag)
            if was != now {
                emit(.key(keysym: k.keysym, kc: k.x11kc, down: now))
            }
        }
        if let k = RdKit.keyInfo(e.keyCode) {
            // 左/右侧按 keyCode 各自定位，修饰位共享同 flag
            switch e.keyCode {
            case 0x38, 0x3C: mod(.shift, k)
            case 0x3B, 0x3E: mod(.control, k)
            case 0x3A, 0x3D: mod(.option, k)
            case 0x37, 0x36: mod(.command, k)
            case 0x39:       mod(.capsLock, k)
            default: break
            }
        }
        modsDown = f.intersection([.shift, .control, .option, .command,
                                   .capsLock])
    }
    /// Release held input before enabling the session's read-only gate, while
    /// retaining keyboard focus on the canvas for a later editable transition.
    func releasePressedInput(releasePointer: Bool = true) {
        for (code,sym) in downSyms { emit(.key(keysym:sym,kc:RdKit.keyInfo(code)?.x11kc ?? 0,down:false)) }
        downSyms.removeAll()
        for (flag,code) in [(NSEvent.ModifierFlags.control,UInt16(0x3B)),(.shift,0x38),(.option,0x3A),(.command,0x37)] where modsDown.contains(flag) {
            if let info = RdKit.keyInfo(code), flag != .command || passthrough { emit(.key(keysym:info.keysym,kc:info.x11kc,down:false)) }
        }
        modsDown = []
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in self?.onPresentationChange?() }
        onModifiersChanged?([])
        btnMask = 0
        lastPressedPoint = nil
        if releasePointer { emit(.releaseAll) }
    }
    override func resignFirstResponder() -> Bool {
        releasePressedInput()
        return super.resignFirstResponder()
    }
    override func resetCursorRects() {
        if let c = remoteCursor {
            addCursorRect(bounds, cursor: c)
        } else {
            addCursorRect(bounds, cursor: .arrow)
        }
    }
    private func draggedFiles(_ sender:NSDraggingInfo) -> [URL]? {
        guard sender.draggingSourceOperationMask.contains(.copy),
              let urls = TerminalFileDrop.urls(from:sender.draggingPasteboard),onFilesHover?() == true else { return nil }
        return urls
    }
    private func endFileDrag() { dropPreview?.dismiss(); dropPreview = nil }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        guard let urls = draggedFiles(sender),let first = urls.first else { endFileDrag(); return [] }
        let preview = dropPreview ?? FileDropPreview(identifier:"desktop-file-drop-overlay")
        dropPreview = preview
        // Keep the preview visible when an original-size desktop scrolls off screen.
        let host = (enclosingScrollView as? RdViewportScrollView)?.superview ?? self
        if let vncDropZone {
            let zone = vncDropZone(first)
            preview.show(in:host,urls:urls,detail:zone.warning ? "VNC" : "VNC · SFTP",zone:zone)
        } else {
            let limited = urls.count > 64
            let zone = FileDropZone(icon:limited ? "info" : "win",title:L("发送到远端文件剪贴板"),
                target:"MS-RDPECLIP → " + first.lastPathComponent,
                hint:limited ? L("一次最多发送 64 项（包含文件夹及子项）") : L("就绪后，在远端目标文件夹按 Ctrl+V 粘贴"),warning:limited)
            preview.show(in:host,urls:urls,detail:"RDP · L1",zone:zone)
        }
        return .copy
    }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender:NSDraggingInfo?) { endFileDrag() }
    override func draggingEnded(_ sender:NSDraggingInfo) { endFileDrag() }
    override func concludeDragOperation(_ sender:NSDraggingInfo?) { endFileDrag() }
    override func prepareForDragOperation(_ sender:NSDraggingInfo) -> Bool {
        guard draggedFiles(sender) != nil else { endFileDrag(); return false }; return true
    }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        endFileDrag()
        guard let urls = draggedFiles(sender) else { return false }
        return onFilesDrop?(urls) ?? false
    }
    deinit { if let b = buf { free(b) } }
}

final class RdQualityPopup: NSPopUpButton {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Theme.RGBA(0x1a2338).color.setFill(); path.fill()
        Theme.RGBA(0x242f4a).color.setStroke(); path.lineWidth = 1; path.stroke()
        let font = NSFont.systemFont(ofSize: 12), color = Theme.RGBA(0xaebad4).color
        let text = (titleOfSelectedItem ?? "") as NSString
        let height = ceil(text.size(withAttributes: [.font: font]).height)
        text.draw(in: NSRect(x: 9, y: (bounds.height-height)/2, width: max(0,bounds.width-33), height: height),
                  withAttributes: [.font: font, .foregroundColor: color])
        hbIcon("chevron-d", size: 13, tint: color).draw(in: NSRect(x: bounds.width-22, y: (bounds.height-13)/2, width: 13, height: 13))
    }
}

/// Sibling of the scroll view: its shadow/focus spread can extend beyond the
/// remote image while the pixels remain clipped at the true image boundary.
final class RdFrameSurface: NSView {
    var focused = false { didSet { if focused != oldValue { restyle() } } }
    var maximized = false { didSet { if maximized != oldValue { restyle() } } }
    private let frameShadow = NSShadow()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = false
        frameShadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        frameShadow.shadowBlurRadius = 20
        frameShadow.shadowOffset = NSSize(width: 0, height: -10)
        setAccessibilityIdentifier("rd-frame-surface")
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let radius: CGFloat = maximized ? (focused ? 2 : 0) : (focused ? 10 : 8)
        // Final CSS restores the shadow together with the keyboard-focus halo.
        shadow = !maximized || focused ? frameShadow : nil
        layer?.cornerRadius = radius
        layer?.backgroundColor = (focused ? Theme.blue.color : NSColor.black).cgColor
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius,
                                   cornerHeight: radius, transform: nil)
        CATransaction.commit()
    }
    override func layout() { super.layout(); restyle() }
}

/// 远程桌面标签页（linux hb-desktop-page.c 移植）：
/// 连接进度 → 桌面；断线 → 旧帧 + 倒计时自动重连；
/// 隧道 = tab 私有 ConnCtl(.forward) 临时 local 转发 127.0.0.1:0。
final class DesktopTab: TermTab, ConnDelegate {
    override func didMove(to window:MainWindow) {
        ctl?.window = popoutWindow ?? window
        if popoutWindow != nil { popoutOwner = window }
        refreshRemoteControls()
    }
    private weak var embeddedOwner: MainWindow?
    private var embeddedIndex = 2
    private(set) var independentWindow = false
    private var restoredPresentation: SessionLayout.DesktopMode?
    func restorePresentation(_ mode:SessionLayout.DesktopMode) { restoredPresentation = mode }
    func activateRestoredPresentationIfReady() {
        guard let mode = restoredPresentation,let owner = view.window as? MainWindow,
              !view.isHiddenOrHasHiddenAncestor else { return }
        switch mode {
        case .embedded: restoredPresentation = nil
        case .window:
            restoredPresentation = nil
            if owner.permitsRemoteImmersion { independentWindow = true; refreshRemoteControls() }
            else { moveToIndependentWindow() }
        case .fullscreen:
            guard connected else { return }
            restoredPresentation = nil; moveToPopout()
        }
        notifyMetadataChanged()
    }
    func prepareWindowTransfer(from source:MainWindow,to target:MainWindow,index:Int) {
        if target.permitsRemoteImmersion {
            if !independentWindow { embeddedOwner = source; embeddedIndex = index }
            independentWindow = true
        } else { independentWindow = false; embeddedOwner = nil }
    }
    func setWindowImmersed(_ on: Bool) {
        guard popoutWindow == nil else { return }
        labelInset?.constant = on ? 86 : 14
    }
    func moveToIndependentWindow() {
        guard !dead,popoutWindow == nil,!independentWindow,
              let source = view.window as? MainWindow,let app = NSApp.delegate as? App else { return }
        let target = app.newSessionWindow()
        if !source.moveTab(self,to:target,at:target.tabs.count) { target.close() }
    }
    func returnToEmbeddedWindow() {
        if popoutWindow != nil { restoreFromPopout() }
        guard independentWindow,let source = view.window as? MainWindow else { return }
        let target: MainWindow
        if let owner = embeddedOwner,owner !== source,(owner.isVisible || owner.isMiniaturized) { target = owner }
        else if let app = NSApp.delegate as? App { target = app.newSessionWindow(); target.permitsRemoteImmersion = false }
        else { return }
        if source.moveTab(self,to:target,at:embeddedIndex) { independentWindow = false; embeddedOwner = nil; refreshRemoteControls() }
    }
    override var referencedHostIDs: Set<String> { hostId.isEmpty ? [] : [hostId] }
    override var sessionListState: SessionListState {
        if restorationPending { return .ready }
        if connected { return .ready }
        if boTimer != nil { return .reconnecting }
        if onboarding?.phase == .failed { return .failed }
        return .connecting
    }
    override var sessionListDetail: String {
        if restorationPending { return super.sessionListDetail }
        if connected, remoteAppFallbackReason != nil { return L("远程桌面 · RAIL 未就绪，已改用整桌") }
        if connected { return useTunnel ? L("远程桌面 · 隧道已建立") : L("远程桌面 · 直连") }
        if sessionListState == .connecting && useTunnel { return L("建立 SSH 隧道…") }
        return sessionListState.label
    }
    override var sessionListIcon: String { proto }
    private var hostId: String
    private let temporaryHost: HostRec?
    private var initialPassword: String?
    private var proto = "vnc"
    /// 主机快照（linux load_host → p->h*）
    private var hname = "", haddr = "", huser = "", hdomain = ""
    private var hport = 0
    private var useTunnel = false, viaId: String?, viaName = ""
    private var viaUser = "", viaSame = false
    private var boundPort = 0
    private var quality: Int = 1       // HB_RD_Q_BALANCED
    private var viewOnly = false, passthrough = false
    private var origSize = false
    private(set) var remoteSettings = RemoteDesktopSettings()
    private(set) var negotiatedColorDepth: Int?
    private var settingsLoaded = false
    private(set) var popoutWindow: RemoteDesktopWindow?
    private weak var popoutOwner: MainWindow?
    private var desktopConstraints: [NSLayoutConstraint] = []
    private var remotePlaceholder: RdPopoutPlaceholder?
    private var settingsModal: HModal? {
        didSet { if settingsModal == nil { remoteAppFallbackController?.modalDismissed() } }
    }
    private var resizeWork: DispatchWorkItem?
    private var backingWork:DispatchWorkItem?
    private var requestedSize: RemoteDesktopLayout?
    private var remoteBar: NSView!
    private var barLabels: NSStackView!, barActions: NSStackView!, barLine: NSView!
    private let fullscreenName = NSTextField(labelWithString: "")
    private let fullscreenHost = NSStackView(),fullscreenSeparator = NSView()
    private weak var routeLock: NSImageView?
    private var barHeight: NSLayoutConstraint!,labelInset: NSLayoutConstraint!,actionInset: NSLayoutConstraint!
    private var floatingToolbar: RdFloatingToolbar?
    private var barInsets: [NSLayoutConstraint] = []
    private var normalWrapTop: NSLayoutConstraint!, fullscreenWrapTop: NSLayoutConstraint!
    private var scrollInsets: [NSLayoutConstraint] = []
    private let resolutionButton = TBtn(L("画面"),icon:"monitor",sm:true,remoteToolbar:true)
    private let viewButton = TBtn(L("视图"),icon:"focus",sm:true,remoteToolbar:true)
    private let clipboardButton = TBtn(L("转发"),icon:"clipboard",sm:true,remoteToolbar:true)
    private let pinButton = TBtn("",icon:"pin",sm:true,remoteToolbar:true)
    private let fullscreenButton = TBtn(L("断开"),icon:"x",sm:true,remoteToolbar:true)
    private weak var activeRemoteMenuButton: TBtn?

    private var rd: RdSession?
    private(set) var remoteAppRequest: RemoteAppLaunchRequest?
    var shortcutKey: String?
    private func stopShortcut() {
        if let key = shortcutKey { RemoteAppShortcut.stopProxy(key); shortcutKey = nil }
    }
    private(set) var remoteAppWindows: RemoteAppWindows?
    var remoteDockEntries: [DockMenuController.Entry] {
        guard !dead, connected, remoteAppActive, let windows = remoteAppWindows else { return [] }
        return windows.dockEntries(host:title)
    }
    private(set) var remoteAppStatus = ""
    var supportsRemoteApp: Bool { proto == "rdp" }
    var remoteAppActive: Bool { remoteAppRequest != nil }
    private var remoteAppModal: HModal? {
        didSet { if remoteAppModal == nil { remoteAppFallbackController?.modalDismissed() } }
    }
    private var remoteAppFailure: String?
    private var remoteAppPanel: NSView?
    private weak var railSwitcher: RailSwitcherBar?
    private var remoteAppStatusField: NSTextField?
    private var remoteAppLaunchButton: TBtn?
    private(set) var remoteAppLauncher: RemoteAppLauncher?
    private var remoteAppFallbackController: RemoteAppFallbackController?
    private(set) var remoteAppFallbackReason: RemoteAppFallbackReason?
    private var ctl: ConnCtl?
    private var tunSess: Session?
    private var connected = false
    private var everConnected = false
    private var gen = 1
    private var boK = 0, countdown = 0
    private var boTimer: Timer?
    private static let boTab = [1, 2, 5, 10, 30]
    private var connectionLog: ConnectionLog?
    private var lastRemoteClip = ""
    private var textClipboardReplacesFiles=false
    private(set) var dead = false

    // 视图
    private lazy var fileTransfers = DesktopFileTransferController(surface:{ [weak self] in self?.desktopView },
        context:{ [weak self] in self?.fileTransferContext() },unavailable:{ [weak self] in self?.showFileTransferUnavailable() },
        saveDirectory:{ [weak self] path in self?.saveFileDirectory(path) ?? false },
        restoreFocus:{ [weak self] in self?.canvas.window?.makeFirstResponder(self?.canvas) })
    private(set) lazy var rdpFiles=RdpClipboardFiles(surface:{ [weak self] in self?.desktopView })
    private(set) lazy var rdpRemoteFiles=RdpRemoteFiles(progress:rdpFiles,notice:{ [weak self] text in
        if let surface=self?.desktopView { terminalInputFeedback(text,in:surface) }
    })
    @discardableResult func dropDesktopFiles(_ urls:[URL]) -> Bool {
        guard connected,!dead,!viewOnly else { return false }
        if proto == "rdp" {
            guard remoteSettings.clipboard.sends,let rd else { return false }
            let accepted=rdpFiles.drop(urls,session:rd);if accepted { textClipboardReplacesFiles=true };return accepted
        }
        return fileTransfers.drop(urls)
    }
    func fileTransferContext() -> DesktopFileTransferController.Context? {
        guard proto == "vnc",useTunnel,let viaId,let endpoint = ctl?.verifiedEndpointIdentity,!endpoint.isEmpty,
              let via = Vault.shared.get(viaId) else { return nil }
        defer { hb_obj_free(via) }
        guard !hb_obj_tombstone(via),let host = Vault.shared.get(hostId) else { return nil }
        defer { hb_obj_free(host) }
        guard !hb_obj_tombstone(host),hb_obj_get_str(host,"proto").str == "vnc",
              hb_obj_get_str(host,"tunnel").str == "ssh",hb_obj_get_str(host,"via").str == viaId,
              hb_obj_get_str(host,"address").str == haddr,
              hb_obj_get_int(host,"port",5900) == Int64(hport) else { return nil }
        let address = hb_obj_get_str(via,"address").str
        guard hb_obj_get_str(via,"proto").str == "ssh",RdKit.isLoopback(haddr) || address.lowercased() == haddr.lowercased() else { return nil }
        var directory = "~/Desktop"
        let saved = hb_obj_get_str(host,"vnc_file_directory").str
        if SftpKit.remotePath(saved,home:"/") != nil { directory = saved }
        return .init(target:.init(hostID:viaId,quickTarget:nil,endpoint:endpoint),directory:directory)
    }
    private func saveFileDirectory(_ path:String) -> Bool {
        guard fileTransferContext() != nil,SftpKit.remotePath(path,home:"/") != nil,
              let host = Vault.shared.get(hostId) else { return false }
        defer { hb_obj_free(host) }
        guard !hb_obj_tombstone(host) else { return false }
        hb_obj_set_str(host,"vnc_file_directory",path)
        return hb_vault_put(Vault.shared.vault,host) == HB_OK
    }
    func showDesktopFiles() { fileTransfers.showDrawer() }
    override func dismissOverlays() { super.dismissOverlays(); fileTransfers.hideDrawer(restoreFocus:false) }
    private func fileTransferWarning() -> String {
        let text:String
        if !useTunnel { text = L("VNC 协议不支持原生文件传输，为此主机绑定 SSH 通道即可开启拖拽传文件") }
        else if let viaId,let via = Vault.shared.get(viaId) {
            let address = hb_obj_get_str(via,"address").str; hb_obj_free(via)
            text = !RdKit.isLoopback(haddr) && address.lowercased() != haddr.lowercased()
                ? L("文件传输需要连接桌面主机自身的 SSH；请在该 SSH 主机内配置跳板链，避免文件被送到跳板机。")
                : L("请先建立此桌面的 SSH 通道，再传输远端文件。")
        } else { text = L("请先建立此桌面的 SSH 通道，再传输远端文件。") }
        return text
    }
    private func showFileTransferUnavailable() {
        let modal = HModal(title:L("VNC 文件传输"),width:460)
        modal.addBody(vWrappedLabel(fileTransferWarning(),font:.systemFont(ofSize:13),token:"text"))
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("编辑主机"),style:.primary,onClick:{ [weak self,weak modal] in
            modal?.dismiss(false,afterDismiss:{ [weak self] in
                guard let self else { return }; self.restoreFromPopout(); self.editHost()
            })
        })
        modal.present(kind:"vnc-files-link",in:popoutWindow ?? view.window) { _ in }
    }

    private var stageView: NSView?
    private var stageConstraints: [NSLayoutConstraint] = []
    private var desktopView: NSView!
    private var canvas: RdCanvasView!
    private var scroll: NSScrollView!
    private var frameSurface: RdFrameSurface!
    private var canvasWrap: NSView!
    private var activeQuality: Int?
    private var qualityHint = ""
    private var dim: NSView!, discOv: NSView!, discLbl: NSTextField!
    private var bannerLbl: NSTextField!, secLbl: NSTextField!
    private var passHint: NSTextField!, roPill: NSTextField!
    private var qPop: NSPopUpButton!
    private var openAlert: NSAlert?           // 自管的 rd prompt/cert
    private var stageLines = ""
    private(set) var onboarding: SSHOnboardingPage?
    private var connectionHost: HostRec?
    private var unattendedConnection=false
    @discardableResult func restoreWithoutInteraction() -> Bool {
        guard !dead,restorationPending,view.window != nil,
              HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:hostId) else { return false }
        unattendedConnection=true
        if !activateRestoredSession() { unattendedConnection=false; return false }
        return true
    }
    private func returnUnattendedToGate(authentication:Bool) {
        guard unattendedConnection else { return }
        unattendedConnection=false; connected=false; gen += 1
        if popoutWindow != nil {
            settingsModal?.dismiss(false); settingsModal=nil
            restoreFromPopout(activate:false); restoredPresentation = .fullscreen
        }
        stopBackoff(); hideDisc(); forceCloseOwnAlert(); detachSession()
        installConnectionPage()
        deferSessionStart(message:authentication ? L("已恢复 · 待认证") : L("已恢复 · 待连接"))
    }

    init(hostId: String, title: String, launch: RemoteAppLaunchRequest? = nil, shortcutKey: String? = nil, quick:DesktopQuickTarget? = nil) {
        self.hostId = hostId
        temporaryHost = quick?.host
        initialPassword = quick?.password
        self.shortcutKey = shortcutKey
        remoteAppRequest = launch
        if let quick { proto = quick.proto }
        else if let o = Vault.shared.get(hostId) {
            proto = hb_obj_get_str(o, "proto").str
            hb_obj_free(o)
        }
        if proto != "rdp" { proto = "vnc" }
        super.init(title: title, view: NSView())
        iconName = "monitor"
        buildDesktop()
        loadHost()
        bannerRefresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    // ---------- 主机快照（linux load_host） ----------
    @discardableResult
    private func loadHost() -> Bool {
        if hostId.isEmpty, let host = temporaryHost {
            hname = host.address; haddr = host.address; hport = host.port
            huser = host.user; hdomain = host.domain
            fullscreenName.stringValue = hname
            refreshRemoteControls()
            return true
        }
        let v = Vault.shared
        guard let h = v.get(hostId) else {
            showError(L("主机对象不存在或已删除"), nil)
            return false
        }
        hname = hb_obj_get_str(h, "name").str
        if hname.isEmpty { hname = hb_obj_get_str(h, "address").str }
        // The toolbar is built before the host snapshot is loaded. Refresh its
        // identity on every load, including reconnects, rather than keeping "".
        fullscreenName.stringValue = hname
        haddr = hb_obj_get_str(h, "address").str
        huser = hb_obj_get_str(h, "user").str
        hdomain = hb_obj_get_str(h, "domain").str
        hport = Int(hb_obj_get_int(h, "port",
                                   Int64(proto == "rdp" ? 3389 : 5900)))
        quality = RdKit.qualityOf(hb_obj_get_str(h, "rd_quality").str)
        if !settingsLoaded { remoteSettings = RemoteDesktopSettings.read(h); settingsLoaded = true }
        refreshRemoteControls()
        let via = hb_obj_get_str(h, "via").str
        useTunnel = !via.isEmpty
            && hb_obj_get_str(h, "tunnel").str == "ssh"
        viaId = useTunnel ? via : nil
        if useTunnel, let vid = viaId {
            guard let vo = v.get(vid) else {
                hb_obj_free(h)
                showError(L("经由 SSH 主机不存在或已删除"), nil)
                return false
            }
            let vn = hb_obj_get_str(vo, "name").str
            let va = hb_obj_get_str(vo, "address").str
            viaName = vn.isEmpty ? va : vn
            viaUser = hb_obj_get_str(vo, "user").str
            viaSame = RdKit.isLoopback(haddr)
                || (!va.isEmpty
                    && haddr.caseInsensitiveCompare(va) == .orderedSame)
            hb_obj_free(vo)
        }
        hb_obj_free(h)
        qPop?.selectItem(at: quality)
        return true
    }

    // ---------- 日志（linux dlog_*） ----------
    private func dlogStart() {
        guard connectionLog == nil, let vault = Vault.shared.vault else { return }
        let protoS = proto == "rdp" ? "RDP" : "VNC"
        connectionLog = ConnectionLog(vault: vault, user: huser, host: hname, hostID: hostId,
                                      proto: useTunnel ? protoS + "/Tunnel" : protoS)
    }
    private func dlogFinish(_ result: String, _ reason: String?) {
        connectionLog?.finish(result, reason: reason)
        connectionLog = nil
    }

    // ---------- rd 启动（linux start_rd） ----------
    private func startRd(_ host: String, _ port: Int, password: String? = nil) {
        var o = hb_rd_opts()
        var allocs: [UnsafeMutablePointer<CChar>] = []
        func cs(_ s: String?) -> UnsafePointer<CChar>? {
            guard let s, !s.isEmpty else { return nil }
            let p = strdup(s)!; allocs.append(p)
            return UnsafePointer(p)
        }
        o.proto = proto == "rdp" ? HB_RD_RDP : HB_RD_VNC
        o.host = cs(host)
        o.port = Int32(port)
        o.user = cs(huser)
        o.domain = cs(hdomain)
        o.password = cs(password ?? (unattendedConnection ? Vault.shared.hostPassword(hostId) : nil))
        o.noninteractive = unattendedConnection
        activeQuality = quality
        o.quality = hb_rd_quality(rawValue: UInt32(quality))
        o.view_only = viewOnly
        o.connect_timeout_s = 15
        o.color_depth = Int32(remoteSettings.colorDepth)
        o.audio = remoteSettings.audio && proto == "rdp"
        o.clipboard = remoteSettings.clipboard.core
        o.remote_app = cs(remoteAppRequest?.program)
        o.remote_app_arguments = cs(remoteAppRequest?.arguments)
        o.remote_app_directory = cs(remoteAppRequest?.directory)
        o.remote_app_local_move = remoteAppRequest != nil
        // Hidden connection chrome has not laid out its scroll view yet.
        // Negotiate against the mounted tab, never an accidental 200×200 fallback.
        let initialWidth = scroll.contentSize.width >= 200 ? scroll.contentSize.width : max(view.bounds.width,view.window?.contentView?.bounds.width ?? 0)
        let initialHeight = scroll.contentSize.height >= 200 ? scroll.contentSize.height : max(200,view.bounds.height-40)
        let dimensions = remoteLayout(width:initialWidth,height:initialHeight)
        o.width = Int32(dimensions.width); o.height = Int32(dimensions.height)
        o.desktop_scale_factor = Int32(dimensions.desktopScale); o.device_scale_factor = Int32(dimensions.deviceScale)
        requestedSize = nil
        if o.proto == HB_RD_RDP {
            o.tls_hostname = cs(haddr)
            let dir = Vault.shared.dataDir
                .appendingPathComponent("freerdp").path
            try? FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            chmod(dir, 0o700)
            o.freerdp_config_dir = cs(dir)

            if let h = Vault.shared.get(hostId) {
                o.cert_fp = cs(hb_obj_get_str(h, "rdp_cert_fp").str)
                hb_obj_free(h)
            }
        }
        let r = RdSession(opts: &o)
        allocs.forEach { memset($0,0,strlen($0)); free($0) }
        guard r.rd != nil else {
            showError(L("无法创建远程桌面会话"), nil)
            return
        }
        rd = r
        if let request = remoteAppRequest {
            let screen = view.window?.screen ?? NSScreen.main
            let frame = screen?.visibleFrame ?? CGRect(x:0,y:0,width:1400,height:900)
            guard let windows = RemoteAppWindows(session:r,origin:CGPoint(x:frame.minX,y:frame.maxY),pixelsPerPoint:CGFloat(dimensions.desktopScale)/100) else {
                rd = nil; r.stopSource(); r.close(); DispatchQueue.global(qos:.userInitiated).async { r.free_() }
                showError(L("无法创建 RemoteApp Metal 画面源，请退出融合模式后重试。"),nil); return
            }
            remoteAppWindows = windows; windows.viewOnly = viewOnly
            let launchAttempt = gen
            let launcher = RemoteAppLauncher(isCurrent:{ [weak self,weak r] in
                guard let self, let r else { return false }
                return !self.dead && self.connected && self.gen == launchAttempt && self.rd === r && self.remoteAppActive && self.remoteAppWindows?.invalidated == false
            },available:{ [weak r] in r?.canLaunchRemoteApp == true },send:{ [weak r] request in r?.launchRemoteApp(request) ?? 0 })
            launcher.favorites = remoteAppFavorites
            launcher.session = r
            launcher.catalogAllowed = { [weak self] in
                guard let self else { return false }
                return !self.viewOnly && !self.unattendedConnection
            }
            launcher.windows = windows
            launcher.onChange = { [weak self] in self?.refreshRemoteAppStatus() }
            launcher.onPolicy = { [weak self] in
                guard let self, self.view.window?.isKeyWindow == true, !self.view.isHiddenOrHasHiddenAncestor else { return }
                self.showRemoteAppPolicy()
            }
            remoteAppLauncher = launcher
            let attempt = gen
            remoteAppFallbackController?.cancel()
            remoteAppFallbackController = RemoteAppFallbackController(isCurrent:{ [weak self,weak r] in
                guard let self, let r else { return false }
                return !self.dead && self.gen == attempt && self.rd === r && self.remoteAppRequest == request
            },blocked:{ [weak self] in
                self?.remoteAppModal != nil || self?.settingsModal != nil
            },fallback:{ [weak self] reason in self?.applyRemoteAppFallback(reason) })
            windows.passthrough = passthrough
            windows.onControl = { [weak r] id,generation,control in r?.remoteWindow(id,generation:generation,control:control) ?? false }
            windows.onInput = { [weak self] input in self?.onCanvasInput(input) }
            windows.onMoveFinish = { [weak r] id,generation,interaction,rect,pointer,pointerDriven in
                r?.finishRemoteMove(id,generation:generation,interaction:interaction,rect:rect,pointer:pointer,pointerDriven:pointerDriven) ?? false
            }
            windows.onMove = { [weak self] in self?.maybeSendClipboard() }
            windows.onFilesHover = { [weak self] in self?.connected == true && self?.viewOnly == false && self?.remoteSettings.clipboard.sends == true }
            windows.onFilesDrop = { [weak self] in self?.dropDesktopFiles($0) ?? false }
            windows.onChange = { [weak self] in self?.refreshRemoteAppStatus() }
            if shortcutKey != nil {
                windows.onLastWindowClosed = { [weak self,weak windows] in
                    guard let self, self.remoteAppWindows === windows, self.connected else { return true }
                    guard self.remoteAppLauncher?.pendingID == nil else { return false }
                    self.stopShortcut()
                    return true
                }
            }
            remoteAppFailure = nil; remoteAppStatus = L("正在协商 RemoteApp…")
            installRemoteAppPanel()
        }
        r.setAudio(remoteSettings.audio && proto == "rdp")
        r.onEvent = { [weak self,weak r] ev in guard let self, let r, self.rd === r, !self.dead else { return }; self.rdEv(ev) }
        if remoteAppActive { canvas?.detach() }
        else { canvas?.sess = r; canvas?.frame(damaged:nil) }
    }

    // ---------- 隧道（linux ConnCtl FORWARD 段） ----------
    private func startTunnel() {
        if ctl == nil {
            let c = ConnCtl(mode: .forward, hostId: viaId,
                            window: popoutWindow ?? view.window)
            c.delegate = self
            c.inlineHostKey = { [weak self] challenge,reply in
                guard let page = self?.onboarding else { reply(.reject); return }
                page.askHostKey(challenge,reply:reply)
            }
            c.inlineSecret = { [weak self] challenge,reply in
                guard let page = self?.onboarding else { reply(nil); return }
                page.askSecret(.init(passphrase:challenge.passphrase,target:false,password:challenge.password,
                    title:challenge.title,attempt:challenge.attempt,remember:challenge.remember),reply:reply)
            }
            ctl = c
        } else {
            ctl?.hostId = viaId
            ctl?.window = popoutWindow ?? view.window
        }
        ctl?.setForward(HB_PF_LOCAL,
            bindAddr: "127.0.0.1", bindPort: 0,
            destAddr: viaSame ? "127.0.0.1" : haddr,
            destPort: Int32(hport))
        ctl?.unattended=unattendedConnection
        ctl?.start(rows: 24, cols: 80)
    }

    // ---------- ConnDelegate（隧道） ----------
    func conn(_ c: ConnCtl, stage idx: Int, line: String,
              mark: Character) {
        stage(idx, line, mark)
    }
    func connOSInfo(_ c: ConnCtl, id: String, pretty: String) {}
    func connSession(_ c: ConnCtl, _ s: Session) {
        tunSess = s
        s.onEvent = { [weak self, weak ctl = self.ctl] ev in
            guard let self else { return }
            var e = ev
            if ctl?.handleEvent(&e) == true { return }
            if ev.type == HB_SESS_EV_FORWARD, let pf = ev.pf {
                self.onPf(pf.pointee)
            }
        }
        s.drain()
    }
    private func onPf(_ st: hb_pf_status) {
        switch st.kind {
        case HB_PF_EV_LISTENING:
            boundPort = Int(st.bound_port)
            onboarding?.remoteTunnel(ready:true)
            let dest = viaSame ? "127.0.0.1" : haddr
            stage(4, String(format:
                L("开通本地转发 127.0.0.1:%d → %@:%d"),
                boundPort, dest, hport), " ")
            bannerRefresh()
            stage(5, String(format: L("%@ 握手中…"),
                            proto == "rdp" ? "RDP" : "VNC"), " ")
            startRd("127.0.0.1", boundPort)
        case HB_PF_EV_WARN:
            stage(-1, st.message.map { String(cString: $0) } ?? "", "e")
        default: break
        }
    }
    func connConnected(_ c: ConnCtl) { onboarding?.remoteTunnel(ready:false) }
    func connFailed(_ c: ConnCtl, code: Int, title: String,
                    details: String?) {
        if unattendedConnection {
            dlogFinish("error",nil)
            let authentication=[0,Int(HB_SSH_ERR_AUTH.rawValue),Int(HB_SSH_ERR_CANCELLED.rawValue),Int(HB_SSH_ERR_HOSTKEY_CHANGED.rawValue),Int(HB_SSH_ERR_HOSTKEY_REJECTED.rawValue)].contains(code)
            returnUnattendedToGate(authentication:authentication); return
        }
        showError(title, details?.isEmpty == false ? details
                                                 : L("连接失败"))
    }
    func connDisconnected(_ c: ConnCtl) {
        dlogFinish("error", "SSH tunnel disconnected")
        if unattendedConnection { returnUnattendedToGate(authentication:false); return }
        connected = false
        /* ctl 自带重连会让两条退避线互踩：关掉，由页面 backoff 统一
         * 驱动（linux 同：HB_CONN_FORWARD 的自动重连归页面）。 */
        c.cancel()
        if everConnected { startBackoff() }
        else { showError(L("SSH 隧道断开"), nil) }
    }
    func connExited(_ c: ConnCtl, code: Int, reason: String) {}

    // ---------- 一轮连接（linux start_attempt） ----------
    private func startAttempt(_ isReconn: Bool) {
        dlogFinish(connected ? "ok" : "cancelled", nil)
        connected = false
        negotiatedColorDepth = nil
        refreshRemoteControls()
        gen += 1
        forceCloseOwnAlert()
        if !isReconn { stageLines = "" }
        stageView?.isHidden = false
        desktopView?.isHidden = stageView?.superview !== desktopView
        statusDot = Theme.dotPend
        guard loadHost() else { if unattendedConnection { returnUnattendedToGate(authentication:false) }; return }
        if unattendedConnection,!HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:hostId) {
            returnUnattendedToGate(authentication:true); return
        }
        if let connectionHost {
            guard hostId.isEmpty || QuickSSHHostStore().matchesTarget(connectionHost) else {
                if unattendedConnection { returnUnattendedToGate(authentication:true); return }
                showError(L("主机已更改或删除，请重新打开连接"),nil); return
            }
            huser = connectionHost.user; hdomain = connectionHost.domain
        }
        dlogStart()
        if !useTunnel {
            stage(0, String(format: L("正在连接 %@:%d…"),
                            haddr, hport), " ")
            let password = initialPassword
            initialPassword = nil
            startRd(haddr, hport, password:password)
            return
        }
        startTunnel()
    }

    // ---------- rd 事件（linux rd_ev_one） ----------
    private func rdEv(_ ev: hb_rd_event) {
        remoteAppWindows?.receive(ev)
        remoteAppFallbackController?.receive(ev)
        switch ev.type {
        case HB_RD_EV_RAIL:
            receiveRemoteAppStatus(ev)
        case HB_RD_EV_STAGE:
            let code = Int(ev.code)
            stageLines += ev.text.str + "\n"
            onboarding?.remoteStage(ev.text.str,stage:code)
        case HB_RD_EV_CONNECTED:
            connected = true; everConnected = true
            onboarding?.remoteLog(L("远程桌面已连接"),glyph:"monitor")
            boK = 0; stopBackoff(); hideDisc()
            let page = onboarding
            let savedID = page?.connected { [weak self,weak page] in
                guard let self, self.onboarding === page, !self.dead, self.connected else { return }
                self.stageView?.isHidden = true; self.desktopView?.isHidden = false
                if !self.remoteAppActive, !self.view.isHiddenOrHasHiddenAncestor { self.view.window?.makeFirstResponder(self.canvas) }
                self.activateRestoredPresentationIfReady()
            }
            if hostId.isEmpty, let savedID, !savedID.isEmpty {
                hostId = savedID
                connectionHost = page?.host
            }
            refreshCapabilities()
            canvas?.sess = remoteAppActive ? nil : rd
            if !remoteAppActive { canvas?.setSize(Int(ev.w), Int(ev.h)) }
            layoutCanvas()
            connectionLog?.connected()
            statusDot = Theme.dotOk
            if !remoteAppActive, onboarding == nil,!view.isHiddenOrHasHiddenAncestor { view.window?.makeFirstResponder(canvas) }
        case HB_RD_EV_COLOR_DEPTH:
            negotiatedColorDepth = Int(ev.code)
            refreshRemoteControls()
        case HB_RD_EV_RESIZE:
            if !remoteAppActive { canvas?.setSize(Int(ev.w), Int(ev.h)) }
            layoutCanvas()
        case HB_RD_EV_FRAME:
            if !remoteAppActive { canvas?.frame(damaged: ev.w > 0 || ev.h > 0
                ? NSRect(x: Double(ev.x), y: Double(ev.y),
                         width: Double(ev.w), height: Double(ev.h))
                : nil) }
            #if DEBUG
            devFpsT.append(Date().timeIntervalSince1970)
            if devFpsT.count > 600 { devFpsT.removeFirst(devFpsT.count - 600) }
            #endif
        case HB_RD_EV_CURSOR:
            if let px = ev.px, ev.w > 0, ev.h > 0 {
                if let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(ev.w),
                    pixelsHigh: Int(ev.h), bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: Int(ev.w) * 4, bitsPerPixel: 32) {
                    if let dst = rep.bitmapData {
                        // BGRA → RGBA 交换 R/B
                        for i in 0..<Int(ev.w) * Int(ev.h) {
                            let o = i * 4
                            dst[o] = px[o + 2]
                            dst[o + 1] = px[o + 1]
                            dst[o + 2] = px[o]
                            dst[o + 3] = px[o + 3]
                        }
                    }
                    let img = NSImage(size: rep.size)
                    img.addRepresentation(rep)
                    canvas?.remoteCursor = NSCursor(image: img,
                        hotSpot: NSPoint(x: CGFloat(ev.hx),
                                         y: CGFloat(ev.hy)))
                    remoteAppWindows?.entries.values.forEach { $0.canvas.remoteCursor = canvas?.remoteCursor }
                }
            }
        case HB_RD_EV_CLIPBOARD:
            if remoteSettings.clipboard.receives, clipboardIsActive, let t = ev.text {
                textClipboardReplacesFiles=false
                lastRemoteClip = t.str
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(t.str, forType: .string)
            }
        case HB_RD_EV_FILE_CLIPBOARD:
            if let rd { rdpFiles.receive(ev,from:rd) }
        case HB_RD_EV_REMOTE_FILES,HB_RD_EV_FILE_RECEIVE:
            if let rd {
                rdpRemoteFiles.receive(ev,from:rd,publish:remoteSettings.clipboard.receives && clipboardIsActive)
                if ev.type==HB_RD_EV_REMOTE_FILES,ev.code==Int32(HB_RD_REMOTE_FILES_AVAILABLE.rawValue),clipboardIsActive {
                    textClipboardReplacesFiles=true
                }
            }
        case HB_RD_EV_CERT:
            if unattendedConnection { rd?.certReply(false); returnUnattendedToGate(authentication:true); return }
            showCert(Int(ev.code), ev.text.str, ev.text2.str)
        case HB_RD_EV_PROMPT:
            if unattendedConnection { rd?.promptReply(user:nil,password:nil,domain:nil); returnUnattendedToGate(authentication:true); return }
            showPrompt(Int(ev.code), ev.text.str)
        case HB_RD_EV_ERROR:
            rdError(Int(ev.code), ev.text.str, ev.text2.str)
        case HB_RD_EV_EXIT:
            dlogFinish(connected ? "ok" : "cancelled", nil)
            if connected {
                connected = false
                if everConnected { startBackoff() }
            }
        default: break
        }
    }
    private func rdError(_ code: Int, _ text: String, _ detail: String) {
        #if DEBUG
        devLastRdError=code
        #endif
        connected = false
        statusDot = Theme.dotErr
        let result: String
        switch code {
        case Int(HB_RD_ERR_CANCELLED.rawValue), Int(HB_RD_ERR_CERT_REJECTED.rawValue): result = "cancelled"
        case Int(HB_RD_ERR_AUTH.rawValue): result = "auth_failed"
        case Int(HB_RD_ERR_TIMEOUT.rawValue): result = "timeout"
        case Int(HB_RD_ERR_REFUSED.rawValue): result = "unreachable"
        default: result = "error"
        }
        dlogFinish(result, detail.isEmpty ? text : detail)
        if unattendedConnection {
            returnUnattendedToGate(authentication:[Int(HB_RD_ERR_AUTH.rawValue),Int(HB_RD_ERR_CERT_REJECTED.rawValue),Int(HB_RD_ERR_CANCELLED.rawValue)].contains(code)); return
        }
        switch code {
        case Int(HB_RD_ERR_DISCONNECTED.rawValue):
            if everConnected { startBackoff() }
            else { showError(L("连接中断"), nil) }
        case Int(HB_RD_ERR_AUTH.rawValue):
            if let page = onboarding, page.phase != .connected {
                stage(-1,text.isEmpty ? L("认证失败：用户名或密码错误") : text,"e")
                detachRemoteClient()
                page.remoteAuthentication(rejected:true) { [weak self,weak page] password in
                    guard let self,let page,self.onboarding === page,!self.dead else { return }
                    guard let password else { self.showError(L("已取消"),nil); return }
                    self.dlogStart()
                    self.startRd(self.useTunnel ? "127.0.0.1" : self.haddr,self.useTunnel ? self.boundPort : self.hport,password:password)
                }
                if page.phase == .failed { stopShortcut(); detachSession() }
                return
            }
            showError(L("认证失败：用户名或密码错误"), detail)
        case Int(HB_RD_ERR_CERT_REJECTED.rawValue):
            showError(L("证书被拒绝"), detail)
        case Int(HB_RD_ERR_CANCELLED.rawValue):
            showError(L("已取消"), detail)
        default:
            showError(text.isEmpty ? L("连接失败") : text, detail)
        }
    }

    // ---------- 对话框（linux show_prompt / show_cert） ----------
    private func forceCloseOwnAlert() {
        if let a = openAlert {
            view.window?.endSheet(a.window)
            openAlert = nil
        }
    }

    private func showPrompt(_ code: Int, _ text: String) {
        forceCloseOwnAlert()
        guard let page = onboarding, let client = rd else { rd?.promptReply(user:nil,password:nil,domain:nil); return }
        stageView?.isHidden = false; desktopView?.isHidden = stageView?.superview !== desktopView
        let generation = gen
        page.remoteAuthentication { [weak self,weak page,weak client] password in
            guard let self,let page,let client,self.onboarding === page,self.rd === client,
                  self.gen == generation,!self.dead else { return }
            guard let password else { client.promptReply(user:nil,password:nil,domain:nil); return }
            client.promptReply(user:page.host.user,password:password,domain:page.host.domain)
        }
    }

    private func showCert(_ code: Int, _ fp: String, _ summary: String) {
        forceCloseOwnAlert()
        let changed = code == 1
        let a = NSAlert()
        if changed { a.alertStyle = .critical }
        a.messageText = changed ? L("警告：远程桌面证书已变更")
                                : L("验证远程桌面证书")
        var info = changed
            ? L("远程主机的证书与本地记录不一致。这可能是重装或配置变更，"
              + "也可能是中间人攻击——除非已带外核实，否则应断开。")
            : L("该远程桌面证书未受信任。请通过带外渠道核对指纹后再信任。")
        if changed, let h = Vault.shared.get(hostId) {
            let old = hb_obj_get_str(h, "rdp_cert_fp").str
            hb_obj_free(h)
            info += "\n\n" + L("旧指纹") + ": " + old
                + "\n" + L("新指纹") + ": " + fp
        } else {
            info += "\n\n" + fp
        }
        if !summary.isEmpty { info += "\n" + summary }
        a.informativeText = info
        if changed {
            a.addButton(withTitle: L("断开"))            // 默认 Return
            a.addButton(withTitle: L("我已核实，更新指纹并继续"))
        } else {
            a.addButton(withTitle: L("信任此证书"))
            a.addButton(withTitle: L("取消"))
        }
        openAlert = a
        let g = gen
        DialogRegistry.shared.present(alert: a,
            kind: changed ? "rd-cert-changed" : "rd-cert",
            in: popoutWindow ?? view.window) { [weak self] ok in
            guard let self else { return }
            self.openAlert = nil
            guard self.gen == g, let rd = self.rd, !self.dead
            else { return }
            let accept = changed ? !ok : ok
            rd.certReply(accept)
            if accept, !fp.isEmpty, let h = Vault.shared.get(self.hostId) {
                hb_obj_set_str(h, "rdp_cert_fp", fp)
                Vault.shared.put(h); hb_obj_free(h)
            }
        }
        // 变更警告：默认焦点在「断开」（firstButton 即默认钮）
    }

    // ---------- 断线/重连（linux backoff 段） ----------
    private func stopBackoff() { boTimer?.invalidate(); boTimer = nil }
    private var reconnectButton: HBtn?
    override var stateDefaultAction: NSButton? {
        super.stateDefaultAction ?? (discOv?.isHidden == false && desktopView?.isHidden == false ? reconnectButton : nil)
    }
    func layoutForRestoration() -> SessionLayout.Tab? {
        guard !hostId.isEmpty else { return nil }
        let mode:SessionLayout.DesktopMode = restoredPresentation ?? (popoutWindow != nil ? .fullscreen : independentWindow ? .window : .embedded)
        return .init(id:id,kind:proto == "rdp" ? .rdp : .vnc,title:generatedTitleForSnapshot,customTitle:customTitle,hostID:hostId,
            remote:.init(settings:remoteSettings,mode:mode,passthrough:passthrough,viewOnly:viewOnly,originalSize:origSize))
    }
    private func showDisc(_ text: String) {
        discLbl.stringValue = text
        discOv.isHidden = false; dim.isHidden = false
        secLbl?.stringValue = L("连接中断")
    }
    private func hideDisc() {
        discOv.isHidden = true; dim.isHidden = true
    }
    private func startBackoff() {
        if remoteAppActive {
            stopBackoff(); showDisc(L("RemoteApp 连接中断；点击重新连接才会再次请求启动应用。")); return
        }
        let idx = boK
        let d = idx < DesktopTab.boTab.count ? DesktopTab.boTab[idx] : 30
        boK += 1
        countdown = d
        showDisc(String(format: L("连接中断 · %ds 后重连"), d))
        stopBackoff()
        let g = gen
        boTimer = Timer.scheduledTimer(withTimeInterval: 1,
                                       repeats: true) { [weak self] _ in
            guard let self, self.gen == g else { return }
            self.countdown -= 1
            if self.countdown <= 0 {
                self.boTimer?.invalidate(); self.boTimer = nil
                self.reconnectNow()
            } else {
                self.showDisc(String(format:
                    L("连接中断 · %ds 后重连"), self.countdown))
            }
        }
    }
    private func reconnectNow() {
        stopBackoff()
        gen += 1
        forceCloseOwnAlert()
        showDisc(L("正在重连…"))
        detachSession()
        installConnectionPage()
        onboarding?.animateEntrance(); onboarding?.focusInitial()
        if onboarding?.phase == .connecting { onboarding?.beginConnection() }
    }

    // ---------- 会话摘除（linux kill_session_async） ----------
    /// 摘走 rd + tunnel session（含对话框应答），后台线程收尾。
    private func detachSession() {
        remoteAppFallbackController?.cancel(); remoteAppFallbackController = nil
        remoteAppLauncher?.invalidate(); remoteAppLauncher = nil
        remoteAppWindows?.invalidate(); remoteAppWindows = nil
        fileTransfers.invalidate()
        rdpRemoteFiles.invalidate()
        rdpFiles.invalidate()
        textClipboardReplacesFiles=false
        let r = rd
        rd = nil
        canvas?.detach()
        if let r { r.onEvent = nil; r.stopSource() }
        tunSess = nil
        let s = ctl?.stealSession()
        ctl?.delegate = nil; ctl?.cancel(); ctl = nil
        s?.onEvent = nil; s?.stopSource()
        if r != nil || s != nil {
            DispatchQueue.main.async {
                DispatchQueue.global(qos: .userInitiated).async {
                    if let r { r.close(); r.free_() }
                    if let s { s.close(); s.free_() }
                }
            }
        }
    }

    private func showError(_ title: String, _ detail: String?) {
        stopShortcut()
        if popoutWindow != nil {
            settingsModal?.dismiss(false); settingsModal = nil; restoreFromPopout()
        }
        stopBackoff(); hideDisc()
        dlogFinish("error",detail?.isEmpty == false ? detail : title)
        stageView?.isHidden = false; desktopView?.isHidden = true
        if let page = onboarding { mountConnectionPage(page,in:view) }
        onboarding?.failed(title,details:detail ?? stageLines)
        statusDot = Theme.dotErr
        detachSession()
    }
    private func detachRemoteClient() {
        remoteAppFallbackController?.cancel(); remoteAppFallbackController = nil
        remoteAppLauncher?.invalidate(); remoteAppLauncher = nil
        remoteAppWindows?.invalidate(); remoteAppWindows = nil
        rdpRemoteFiles.invalidate()
        rdpFiles.invalidate()
        textClipboardReplacesFiles=false
        let client = rd; rd = nil; canvas?.detach()
        client?.onEvent = nil; client?.stopSource()
        // An ERROR can arrive inside drain(). Finish that main-queue callback
        // before the worker handle is freed on a background queue.
        if let client { DispatchQueue.main.async {
            DispatchQueue.global(qos:.userInitiated).async { client.close(); client.free_() }
        } }
    }

    // ---------- 输入分发（linux in_*） ----------
    private func onCanvasInput(_ i: RdCanvasView.RdInput) {
        guard let rd else { return }
        switch i {
        case .pointer(let x, let y, let m):
            if !viewOnly { rd.pointer(x, y, m) }
        case .wheel(let x, let y, let m, let n):
            guard !viewOnly else { return }
            for _ in 0..<n {
                rd.pointer(x, y, m)
                rd.pointer(x, y, m & ~0x78)
            }
        case .key(let sym, let kc, let down):
            if !viewOnly { rd.key(sym, kc, down) }
        case .releaseAll:
            if !viewOnly { rd.releasePointer() }
        }
    }

    // ---------- 剪贴板（linux maybe_send_clipboard） ----------
    private func maybeSendClipboard() {
        guard let rd, connected, !viewOnly, remoteSettings.clipboard.sends, clipboardIsActive else { return }
        /* linux is_active：仅活动 tab 上传本地剪贴板 */
        let pb = NSPasteboard.general
        if proto == "rdp",!rdpFiles.permitsTextForwarding(changeCount:pb.changeCount) { return }
        guard let txt = pb.string(forType: .string),
              textClipboardReplacesFiles || txt != lastRemoteClip else { return }
        textClipboardReplacesFiles=false
        lastRemoteClip = txt
        rd.clipboard(txt)
    }
    private func pollClipboard() {
        // AppKit 无剪贴板变化信号：changeCount 轮询（1s）
        let pb = NSPasteboard.general
        var last = pb.changeCount
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true)
        { [weak self] t in
            guard let self, !self.dead else { t.invalidate(); return }
            let c = pb.changeCount
            if c != last { last = c; self.maybeSendClipboard() }
        }
    }
    private func cad() {
        guard !viewOnly, !dead, connected, let rd else { return }
        for k in RdKit.cad { rd.key(k.keysym, k.kc, true) }
        for k in RdKit.cad.reversed() { rd.key(k.keysym, k.kc, false) }
    }
    private func sendWin() {
        guard !viewOnly, !dead, connected, let rd else { return }
        rd.key(RdKit.winKey.keysym, RdKit.winKey.kc, true)
        rd.key(RdKit.winKey.keysym, RdKit.winKey.kc, false)
    }

    // ---------- 横幅 ---------- 
    private func bannerRefresh() {
        if useTunnel {
            let dest = viaSame ? "127.0.0.1" : haddr
            bannerLbl.stringValue = String(format:
                L("经由 %@@%@ SSH 隧道 · 127.0.0.1:%d → 目标 %@:%d · "
                + "目标服务未暴露公网"),
                viaUser.isEmpty ? "?" : viaUser,
                viaName.isEmpty ? "?" : viaName,
                boundPort, dest, hport)
        } else {
            bannerLbl.stringValue = String(format: L("直连 %@:%d"),
                                           haddr, hport)
        }
        bannerLbl.toolTip = bannerLbl.stringValue
        let target = hname.isEmpty ? haddr : hname
        bannerLbl.stringValue = useTunnel ? (viaName.isEmpty ? viaUser : viaName) + " → " + target : target
    }
    private func refreshCapabilities(_ modifiers: NSEvent.ModifierFlags = []) {
        guard connected else {
            secLbl?.stringValue = sessionListState.label
            secLbl?.textColor = Theme.dyn("rdBannerFg")
            return
        }
        let held = [(NSEvent.ModifierFlags.control, "CTRL"), (.option, "ALT")]
            .filter { modifiers.contains($0.0) }.map { $0.1 }
        secLbl?.stringValue = held.isEmpty
            ? (remoteAppFallbackReason != nil ? L("整桌 · RAIL 不可用") : proto == "rdp" ? L("RDP 已连接") : L("VNC 已连接")) : held.joined(separator: " + ")
        secLbl?.textColor = held.isEmpty ? Theme.dyn("rdBannerFg") : Theme.green.color
        secLbl?.toolTip = remoteAppFallbackReason?.message ?? L("认证方式与编码未提供协商结果")
    }
    @objc private func qualityPick(_ p: NSPopUpButton) {
        let i = p.indexOfSelectedItem
        guard (0..<3).contains(i), let vault = Vault.shared.vault,
              let h = Vault.shared.get(hostId) else { return }
        defer { hb_obj_free(h) }
        hb_obj_set_str(h, "rd_quality", RdKit.qualityStr(i))
        guard hb_vault_put(vault, h) == HB_OK else {
            p.selectItem(at: quality)
            OperationFeedback.info(L("无法保存画质设置，请重试"), in: view, kind: .err)
            return
        }
        quality = i
        if proto == "vnc", connected {
            rd?.setQuality(i)
            activeQuality = i
            qualityHint = L("已发送 VNC 编码调整请求；实际编码取决于服务器")
        } else {
            qualityHint = L("已保存；下次连接生效，当前连接画质保持不变")
        }
        p.toolTip = qualityHint
        OperationFeedback.info(String(format: L("画质：%@ · %@"), RdKit.qualityLabel(i), qualityHint), in: view)
        if view.window?.attachedSheet == nil { view.window?.makeFirstResponder(canvas) }
    }
    @objc private func roToggle(_ s: NSMenuItem) {
        let next = s.state != .on
        if next && !viewOnly {
            remoteAppWindows?.cancelLocalMove()
            canvas.releasePressedInput()
            remoteAppWindows?.entries.values.forEach { $0.canvas.releasePressedInput() }
        }
        rd?.setViewOnly(next)
        viewOnly = next
        remoteAppWindows?.viewOnly = next
        refreshRemoteAppStatus()
        s.state = viewOnly ? .on : .off
        roPill.isHidden = !viewOnly
        SessionLayoutEvents.changed()
    }
    @objc private func fitToggle(_ s: NSMenuItem) {
        origSize = s.state == .on    // 当前勾选为适应窗口，点击后切换为原始大小
        s.state = origSize ? .off : .on
        canvas.orig = origSize
        SessionLayoutEvents.changed()
        layoutCanvas()
    }
    @objc private func passToggle(_ s: NSMenuItem) {
        passthrough = s.state != .on
        s.state = passthrough ? .on : .off
        canvas.passthrough = passthrough
        remoteAppWindows?.passthrough = passthrough
        passHint.isHidden = !passthrough
        SessionLayoutEvents.changed()
    }
    @objc private func menuCad() { cad() }
    @objc private func menuWin() { sendWin() }
    @objc private func discReconnect() { reconnectNow() }
    @objc private func discClose() { closeSelf() }
    @objc private func closeSelf() {
        guard let w = popoutOwner ?? view.window as? MainWindow,
              let i = w.tabs.firstIndex(where: { $0 === self })
        else { return }
        w.closeTab(i)
    }
    @objc private func retry() {
        if onboarding?.phase == .failed { onboarding?.startOver() }
        else { reconnectNow() }
    }
    @objc private func editHost() {
        (view.window as? MainWindow)?.editHostById(hostId)
    }

    // ---------- 视图构建 ----------
    private func stage(_ idx: Int, _ line: String, _ mark: Character) {
        guard !line.isEmpty else { return }
        stageLines += line + "\n"
        onboarding?.remoteLog(line,glyph:idx == 0 ? "globe" : idx == 1 ? "plug" : idx == 4 ? "fwd" : idx == 5 ? "monitor" : "key",error:mark == "e")
    }
    private func installConnectionPage() {
        let store = HostStore(); store.reload()
        var host = store.hosts.first { $0.id == hostId } ?? temporaryHost ?? HostRec(id:hostId)
        host.proto = proto
        if let connectionHost, hostId.isEmpty || QuickSSHHostStore().matchesTarget(connectionHost) {
            host.user = connectionHost.user; host.domain = connectionHost.domain
        }
        onboarding?.invalidate(); stageView?.removeFromSuperview()
        let page = SSHOnboardingPage(host:host)
        onboarding = page; stageView = page
        page.setAccessibilityIdentifier("rd-stage-scroll")
        mountConnectionPage(page,in:popoutWindow == nil ? view : desktopView)
        page.onConnect = { [weak self] host,_ in
            guard let self,!self.dead else { return }
            self.connectionHost = host
            self.detachSession(); self.startAttempt(false)
        }
        page.onClose = { [weak self] in self?.closeSelf() }
        page.onReset = { [weak self] in
            #if DEBUG
            self?.devLastRdError = 0
            #endif
            self?.gen += 1; self?.forceCloseOwnAlert(); self?.detachSession()
            self?.stageLines = ""; self?.stopBackoff()
        }
        page.onRemoteSettings = { [weak self] in self?.showRemoteSettings() }
        page.onAdvancedSaved = { [weak self] saved,_ in
            guard let self,!self.dead else { return }
            self.initialPassword = nil
            if saved.proto == self.proto {
                self.hostId = saved.id
                self.connectionHost = nil; self.gen += 1; self.detachSession(); self.installConnectionPage()
                self.onboarding?.focusInitial()
                if self.onboarding?.phase == .connecting { self.onboarding?.beginConnection() }
            } else if let window = self.view.window as? MainWindow {
                window.openSSH(hostId:saved.id,quickTarget:nil,title:saved.label); window.closeTab(id:self.id)
            }
        }
    }
    private func mountConnectionPage(_ page: SSHOnboardingPage, in parent: NSView) {
        NSLayoutConstraint.deactivate(stageConstraints)
        page.removeFromSuperview(); page.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(page)
        stageConstraints = [page.leadingAnchor.constraint(equalTo:parent.leadingAnchor),
            page.trailingAnchor.constraint(equalTo:parent.trailingAnchor),
            page.topAnchor.constraint(equalTo:parent.topAnchor),page.bottomAnchor.constraint(equalTo:parent.bottomAnchor)]
        NSLayoutConstraint.activate(stageConstraints)
    }

    private func buildDesktop() {
        let dv = NSView()
        dv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dv)
        desktopConstraints = [
            dv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dv.topAnchor.constraint(equalTo: view.topAnchor),
            dv.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
        NSLayoutConstraint.activate(desktopConstraints)
        desktopView = dv
        dv.isHidden = true
        installConnectionPage()

        // 横幅（prototype .tunnel-banner：#10233c 底 + #1c3a5e 底边 + #7db8f2 文字）
        let bar = NSView()
        remoteBar = bar
        bar.wantsLayer = true
        bar.layer?.hbBg = "rdBanner"
        bar.translatesAutoresizingMaskIntoConstraints = false
        dv.addSubview(bar)
        let barLine = NSView(); self.barLine = barLine
        barLine.wantsLayer = true
        barLine.layer?.hbBg = "rdLine"
        barLine.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(barLine)
        let lockI = NSImageView(image: hbIcon("lock", size: 13,
                                              tint: Theme.dyn("rdBannerFg")))
        routeLock = lockI
        lockI.translatesAutoresizingMaskIntoConstraints = false
        bannerLbl = NSTextField(labelWithString: "")
        bannerLbl.font = .systemFont(ofSize: 12)
        bannerLbl.hbText = "rdBannerFg"
        bannerLbl.lineBreakMode = .byTruncatingTail
        bannerLbl.translatesAutoresizingMaskIntoConstraints = false
        bannerLbl.setContentCompressionResistancePriority(.defaultLow,
                                                        for: .horizontal)
        passHint = NSTextField(labelWithString: L("快捷键透传中"))
        passHint.textColor = .systemOrange
        passHint.font = .systemFont(ofSize: 10)
        passHint.isHidden = true
        passHint.translatesAutoresizingMaskIntoConstraints = false
        passHint.setAccessibilityIdentifier("rd-pass-hint")
        roPill = NSTextField(labelWithString: L("只读"))
        roPill.font = .systemFont(ofSize: 10)
        roPill.textColor = .white
        roPill.wantsLayer = true
        roPill.layer?.cornerRadius = 7
        roPill.layer?.backgroundColor = NSColor.systemGray.cgColor
        roPill.isHidden = true
        roPill.translatesAutoresizingMaskIntoConstraints = false
        roPill.setAccessibilityIdentifier("rd-ro-pill")
        secLbl = NSTextField(labelWithString: "")
        secLbl.hbText = "rdBannerFg"
        secLbl.font = .systemFont(ofSize: 12)
        secLbl.translatesAutoresizingMaskIntoConstraints = false
        secLbl.setAccessibilityIdentifier("rd-sec")
        qPop = RdQualityPopup()
        qPop.isBordered = false
        qPop.appearance = NSAppearance(named: .darkAqua)
        qPop.font = .systemFont(ofSize: 12)
        qPop.toolTip = proto == "rdp" ? L("画质在下次连接时生效") : L("画质调整将发送至服务器")
        qPop.addItems(withTitles: [RdKit.qualityLabel(0),
                                 RdKit.qualityLabel(1),
                                 RdKit.qualityLabel(2)])
        qPop.selectItem(at: quality)
        qPop.bezelStyle = .inline
        qPop.target = self; qPop.action = #selector(qualityPick(_:))
        qPop.translatesAutoresizingMaskIntoConstraints = false
        qPop.setAccessibilityIdentifier("rd-quality")
        qPop.isHidden = true
        let controls = [resolutionButton,clipboardButton,viewButton,fullscreenButton]
        for button in [resolutionButton,clipboardButton,viewButton] { button.dropdownOpen = false }
        for button in controls { button.applyTheme(TermTheme.for("harbor")) }
        resolutionButton.target = self; resolutionButton.action = #selector(openResolutionMenu(_:))
        clipboardButton.target = self; clipboardButton.action = #selector(openClipboardMenu(_:))
        viewButton.target = self; viewButton.action = #selector(openViewMenu(_:))
        fullscreenButton.target = self; fullscreenButton.action = #selector(endRemotePresentation)
        for (button,id) in zip(controls,["rd-open-resolution","rd-open-clipboard","rd-open-view","rd-disconnect"]) { button.setAccessibilityIdentifier(id) }
        let actions = NSStackView(views: controls); actions.spacing = 7; actions.alignment = .centerY
        barActions = actions
        actions.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(actions)
        pinButton.setButtonType(.pushOnPushOff)
        pinButton.target = self; pinButton.action = #selector(toggleToolbarPin)
        pinButton.setAccessibilityIdentifier("rd-fullscreen-pin"); pinButton.isHidden = true
        pinButton.applyTheme(TermTheme.for("harbor"))
        fullscreenName.font = .boldSystemFont(ofSize:12); fullscreenName.textColor = Theme.RGBA(0xe8eefc).color
        fullscreenName.stringValue = hname
        var hostOS = proto == "vnc" ? "vnc" : "rdp"
        if let object = Vault.shared.get(hostId) {
            let saved = hb_obj_get_str(object,"os").str; if !saved.isEmpty { hostOS = saved }; hb_obj_free(object)
        }
        let hostIcon = NSImageView(image:hbIcon(osTile(hostOS).icon,size:16,tint:Theme.RGBA(0xe8eefc).color))
        hostIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([hostIcon.widthAnchor.constraint(equalToConstant:16),hostIcon.heightAnchor.constraint(equalToConstant:16)])
        fullscreenHost.addArrangedSubview(hostIcon);fullscreenHost.addArrangedSubview(fullscreenName)
        fullscreenHost.spacing = 6;fullscreenHost.alignment = .centerY
        fullscreenHost.edgeInsets = NSEdgeInsets(top:0,left:4,bottom:0,right:4)
        fullscreenHost.setAccessibilityIdentifier("rd-fullscreen-host");fullscreenHost.isHidden = true
        fullscreenSeparator.wantsLayer = true;fullscreenSeparator.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        fullscreenSeparator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([fullscreenSeparator.widthAnchor.constraint(equalToConstant:1),fullscreenSeparator.heightAnchor.constraint(equalToConstant:18)])
        fullscreenSeparator.setAccessibilityIdentifier("rd-fullscreen-separator");fullscreenSeparator.isHidden = true
        let labels = NSStackView(views: [pinButton, lockI, fullscreenHost, fullscreenSeparator, bannerLbl, passHint, roPill, secLbl])
        barLabels = labels
        labels.orientation = .horizontal; labels.alignment = .centerY; labels.spacing = 7
        labels.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(labels)
        bar.addSubview(qPop)
        // 画布区（prototype .desktop-wrap：#10141f + 18px 内边距）
        let wrap = NSView()
        wrap.wantsLayer = true
        wrap.layer?.hbBg = "rdBg"
        wrap.translatesAutoresizingMaskIntoConstraints = false
        dv.addSubview(wrap)
        canvasWrap = wrap
        wrap.layer?.masksToBounds = true
        frameSurface = RdFrameSurface()
        wrap.addSubview(frameSurface)
        let viewport = RdViewportScrollView()
        viewport.onLayout = { [weak self] in self?.layoutCanvas() }
        scroll = viewport
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(scroll)
        canvas = RdCanvasView()
        canvas.onPresentationChange = { [weak self] in self?.updateFrameSurface() }
        canvas.onBackingScaleChange = { [weak self] in self?.scheduleBackingLayout() }
        canvas.onModifiersChanged = { [weak self] flags in self?.refreshCapabilities(flags) }
        canvas.onEscape = { [weak self] in
            guard let window = self?.popoutWindow, window.attachedSheet == nil else { return false }
            if VMenu.isOpen(in:window) { VMenu.close() } else { window.returnToTab() }; return true
        }
        canvas.onInput = { [weak self] i in self?.onCanvasInput(i) }
        canvas.onFilesHover = { [weak self] in
            guard let self,self.connected,!self.dead,!self.viewOnly else { return false }
            return self.proto == "vnc" || (self.proto == "rdp" && self.rd != nil && self.remoteSettings.clipboard.sends)
        }
        if proto == "vnc" {
            canvas.vncDropZone = { [weak self] first in
                DesktopFileTransferController.preview(first,context:self?.fileTransferContext(),warning:self?.fileTransferWarning() ?? "")
            }
        }
        canvas.onFilesDrop = { [weak self] urls in self?.dropDesktopFiles(urls) ?? false }
        canvas.onMove = { [weak self] _ in self?.maybeSendClipboard() }
        scroll.documentView = canvas
        dim = NSView()
        dim.wantsLayer = true
        dim.layer?.backgroundColor = NSColor.black
            .withAlphaComponent(0.45).cgColor
        dim.translatesAutoresizingMaskIntoConstraints = false
        dim.isHidden = true
        wrap.addSubview(dim)
        discOv = NSView()
        discOv.wantsLayer = true
        discOv.layer?.backgroundColor = NSColor.black
            .withAlphaComponent(0.6).cgColor
        discOv.layer?.cornerRadius = 8
        discOv.translatesAutoresizingMaskIntoConstraints = false
        discOv.isHidden = true
        discLbl = NSTextField(wrappingLabelWithString: L("连接中断"))
        discLbl.alignment = .center
        discLbl.textColor = .white
        discLbl.font = .systemFont(ofSize: 13)
        discLbl.translatesAutoresizingMaskIntoConstraints = false
        discLbl.setAccessibilityIdentifier("rd-disc")
        let reB = HBtn(L("立即重连"), style: .primary)
        reconnectButton = reB
        reB.target = self; reB.action = #selector(discReconnect)
        reB.keyEquivalent = "\r"
        reB.keyEquivalentModifierMask = []
        reB.translatesAutoresizingMaskIntoConstraints = false
        reB.setAccessibilityIdentifier("rd-reconnect")
        let clB = HBtn(L("关闭"))
        clB.target = self; clB.action = #selector(discClose)
        clB.translatesAutoresizingMaskIntoConstraints = false
        clB.setAccessibilityIdentifier("rd-disc-close")
        for button in [reB, clB] {
            button.constrainToContent(minimumWidth: 72)
        }
        let discActions = NSStackView(views: [reB, clB])
        discActions.spacing = 8; discActions.translatesAutoresizingMaskIntoConstraints = false
        [discLbl, discActions].forEach { discOv.addSubview($0) }
        wrap.addSubview(discOv)
        barInsets = [bar.leadingAnchor.constraint(equalTo:dv.leadingAnchor),bar.trailingAnchor.constraint(equalTo:dv.trailingAnchor),bar.topAnchor.constraint(equalTo:dv.topAnchor)]
        normalWrapTop = wrap.topAnchor.constraint(equalTo:bar.bottomAnchor)
        fullscreenWrapTop = wrap.topAnchor.constraint(equalTo:dv.topAnchor)
        scrollInsets = [scroll.leadingAnchor.constraint(equalTo:wrap.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:wrap.trailingAnchor),scroll.topAnchor.constraint(equalTo:wrap.topAnchor),scroll.bottomAnchor.constraint(equalTo:wrap.bottomAnchor)]
        NSLayoutConstraint.activate(barInsets + scrollInsets + [normalWrapTop])
        // Normal banner includes the 1pt bottom rule (26 + 7 + 7 + 1).
        barHeight = bar.heightAnchor.constraint(equalToConstant:41)
        labelInset = labels.leadingAnchor.constraint(equalTo:bar.leadingAnchor,constant:14)
        actionInset = actions.trailingAnchor.constraint(equalTo:bar.trailingAnchor,constant:-14)
        NSLayoutConstraint.activate([
            barHeight,
            barLine.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            barLine.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            barLine.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            barLine.heightAnchor.constraint(equalToConstant: 1),
            labelInset,
            labels.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -8),
            bannerLbl.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
            actionInset,
            actions.centerYAnchor.constraint(equalTo:bar.centerYAnchor),

            wrap.leadingAnchor.constraint(equalTo: dv.leadingAnchor),
            wrap.trailingAnchor.constraint(equalTo: dv.trailingAnchor),
            wrap.bottomAnchor.constraint(equalTo: dv.bottomAnchor),
            dim.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            dim.topAnchor.constraint(equalTo: wrap.topAnchor),
            dim.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            discOv.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
            discOv.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
            discOv.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
            discLbl.leadingAnchor.constraint(equalTo: discOv.leadingAnchor, constant: 16),
            discLbl.trailingAnchor.constraint(equalTo: discOv.trailingAnchor, constant: -16),
            discLbl.topAnchor.constraint(equalTo: discOv.topAnchor,
                                         constant: 18),
            discActions.topAnchor.constraint(equalTo: discLbl.bottomAnchor, constant: 14),
            discActions.centerXAnchor.constraint(equalTo: discOv.centerXAnchor),
            discActions.leadingAnchor.constraint(greaterThanOrEqualTo: discOv.leadingAnchor, constant: 16),
            discActions.bottomAnchor.constraint(equalTo: discOv.bottomAnchor, constant: -16),
        ])
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scroll.contentView, queue: .main)
        { [weak self] _ in self?.layoutCanvas() }
        canvas.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        layoutCanvas()
        pollClipboard()
    }
    /// 画布尺寸跟随可视区（fit）或远端尺寸（orig）。
    private func layoutCanvas() {
        // Fit mode has no scrollable extent. Leaving legacy scrollers enabled
        // makes their auto-hide resize the clip again after fitting the canvas.
        if scroll.hasVerticalScroller != origSize { scroll.hasVerticalScroller = origSize }
        if scroll.hasHorizontalScroller != origSize { scroll.hasHorizontalScroller = origSize }
        var clip = scroll.contentView.bounds.size
        if clip.width < 2 || clip.height < 2 {
            clip = scroll.frame.size
        }
        let scale = proto == "rdp" ? min(5,max(1,Double(canvas.window?.backingScaleFactor ?? 1))) : 1
        canvas.framebufferScale = scale
        if origSize {
            canvas.frame = NSRect(x: 0, y: 0,
                width: max(clip.width, CGFloat(Double(canvas?.fbW ?? 0)/scale)),
                height: max(clip.height, CGFloat(Double(canvas?.fbH ?? 0)/scale)))
        } else {
            canvas.frame = NSRect(origin: .zero, size: clip)
            if scroll.contentView.bounds.origin != .zero {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        canvas.needsDisplay = true
        layoutFloatingToolbar()
        updateFrameSurface()
        scheduleRemoteResize()
    }
    private func updateFrameSurface() {
        guard let canvas, let canvasWrap, let frameSurface else { return }
        let maximized = remoteSettings.resolution == "auto"
        for (index,inset) in scrollInsets.enumerated() {
            let value: CGFloat = maximized ? 0 : index%2 == 0 ? 14 : -14
            if inset.constant != value { inset.constant = value }
        }
        canvas.frameCornerRadius = maximized ? 0 : 8
        frameSurface.maximized = maximized
        let r = canvas.drawRect()
        let rect = canvas.convert(NSRect(x: r.x, y: r.y, width: r.w, height: r.h), to: canvasWrap)
        frameSurface.focused = canvas.focusRingVisible
        frameSurface.frame = rect.insetBy(dx: canvas.focusRingVisible ? -2 : 0, dy: canvas.focusRingVisible ? -2 : 0)
        frameSurface.isHidden = r.w <= 0 || r.h <= 0
        frameSurface.needsLayout = true
        refreshResolutionTitle()
        refreshPopoutPlaceholder()
    }
    private func layoutFloatingToolbar() {
        guard let floatingToolbar else { return }
        floatingToolbar.fit(in:desktopView.bounds,preferredWidth:barLabels.fittingSize.width+barActions.fittingSize.width+28,preferredHeight:barHeight.constant)
    }
    /// 布局定稿后开始一轮连接（对齐 SSHTab.startSession 时机）。
    override func startSession() {
        guard !dead else { return }
        activateRestoredPresentationIfReady()
        onboarding?.animateEntrance(); if !unattendedConnection { onboarding?.focusInitial() }
        if onboarding?.phase == .connecting { onboarding?.beginConnection() }
    }

    // ---------- dev 钩子（DEBUG only；dev.sock `rd*` 命令） ----------
    #if DEBUG
    private var devFpsT: [Double] = []
    private var devLastRdError=0
    /// `rd`：页面状态 JSON。
    var devState: String {
        let o: [String: Any] = [
            "proto": proto, "connected": connected,
            "lastRdError": devLastRdError,
            "resolution": remoteSettings.resolution, "colorDepth": remoteSettings.colorDepth,
            "negotiatedColorDepth": negotiatedColorDepth ?? 0,
            "audioBytes": rd?.rd.map { hb_rd_audio_bytes($0) } ?? 0,
            "h264Frames": rd?.rd.map { hb_rd_h264_frames($0) } ?? 0,
            "h264Hardware": rd?.rd.map { hb_rd_h264_hardware($0) } ?? false,
            "renderBackend": canvas?.imageLayer == nil ? "Core Graphics" : "Core Animation",
            "frameNotifications": canvas?.frameNotifications ?? 0,
            "frameCopies": canvas?.frameCopies ?? 0,
            "copiedFrameBytes": canvas?.copiedBytes ?? 0,
            "audio": remoteSettings.audio, "clipboard": remoteSettings.clipboard.rawValue,
            "popout": popoutWindow != nil, "session": rd?.rd.map { String(describing:$0) } ?? "",
            "requestedWidth": requestedSize?.width ?? 0, "requestedHeight": requestedSize?.height ?? 0,
            "desktopScale": requestedSize?.desktopScale ?? 100,"deviceScale": requestedSize?.deviceScale ?? 100,
            "boundPort": boundPort, "useTunnel": useTunnel,
            "via": viaName, "quality": quality, "activeQuality": activeQuality ?? -1,
            "qualityHint": qualityHint, "capabilities": secLbl?.stringValue ?? "",
            "viewOnly": viewOnly, "passthrough": passthrough,
            "fbW": canvas?.fbW ?? 0, "fbH": canvas?.fbH ?? 0,
            "countdown": countdown,
            "desktop": !(desktopView?.isHidden ?? true),
            "errorShown": onboarding?.phase == .failed,
            "connectionPhase": onboarding.map { String(describing:$0.phase) } ?? "",
            "authAttempt": onboarding?.authAttempt ?? 0,
            "connectionSteps": onboarding?.progress.model.map(\.key) ?? [],
            "banner": bannerLbl?.stringValue ?? "",
            "disc": !(discOv?.isHidden ?? true),
        ]
        let d = (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
        return String(data: d, encoding: .utf8) ?? "{}"
    }
    /// `rd-type <text>`：逐字符 keysym down/up。
    func devType(_ s: String) {
        for ch in s.unicodeScalars {
            let sym = RdKit.charKeysym(ch.value)
            guard sym != 0 else { continue }
            rd?.key(sym, 0, true); rd?.key(sym, 0, false)
        }
    }
    /// `rd-click <x> <y> [btn]`：fb 坐标点击（1/2/3）。
    func devClick(_ x: Int, _ y: Int, _ btn: UInt32 = 1) {
        rd?.pointer(x, y, btn); rd?.pointer(x, y, 0)
    }
    /// `rd-move <x> <y>`。
    func devMove(_ x: Int, _ y: Int) { rd?.pointer(x, y, 0) }
    /// `rd-key <keysym-hex>` down/up。
    func devKey(_ sym: UInt32) {
        rd?.key(sym, 0, true); rd?.key(sym, 0, false)
    }
    /// `rd-clip <text>`：写本地剪贴板并立即上传远端。
    func devClip(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents(); pb.setString(s, forType: .string)
        lastRemoteClip = ""; maybeSendClipboard()
    }
    /// Legacy `rd-fps [sec]`: observed FRAME notifications, not presented FPS.
    func devFps(_ sec: Double = 0) -> String {
        let now = Date().timeIntervalSince1970
        let win = sec > 0 ? sec : 10
        let n = devFpsT.filter { now - $0 <= win }.count
        return String(format: "%.1f FRAME updates/s (%d notifications / %.0fs; not display FPS)",
                      Double(n) / win, n, win)
    }
    #endif

    // ---------- Tab 生命周期 ----------
    override var running: Bool { connected }
    /// linux hb_desktop_page_connected 分支：已连桌面 +1。
    override var onlineCount: Int { connected ? 1 : 0 }
    /// linux hb_desktop_page_disconnect：hb_rd_close（断开后走
    /// 已有 backoff 重连流程）。
    override func disconnect() {
        dlogFinish(connected ? "ok" : "cancelled", nil)
        rd?.close()
    }
    /// 唤醒重连走页内 backoff（linux 同路径），不经 restart()。
    override var wakeReconnectable: Bool { false }
    override func kill() {
        remoteAppFallbackController?.cancel(); remoteAppFallbackController = nil
        remoteAppLauncher?.invalidate(); remoteAppLauncher = nil
        remoteAppModal?.dismiss(false); remoteAppModal = nil
        remoteAppWindows?.invalidate(); remoteAppWindows = nil
        fileTransfers.invalidate()
        rdpRemoteFiles.invalidate()
        rdpFiles.invalidate()
        dlogFinish(connected ? "ok" : "cancelled", nil)
        dead = true
        stopShortcut()
        if let desktopView { OperationFeedback.dismiss(from: desktopView) }
        onboarding?.invalidate()
        resizeWork?.cancel(); resizeWork = nil
        backingWork?.cancel(); backingWork = nil
        settingsModal?.dismiss(false); settingsModal = nil
        restoreFromPopout(activate:false)
        gen += 1
        stopBackoff()
        forceCloseOwnAlert()
        connected = false
        let r = rd; rd = nil
        canvas?.detach()
        r?.onEvent = nil; r?.stopSource()
        tunSess = nil
        ctl?.delegate = nil
        let s = ctl?.stealSession()
        ctl?.cancel()
        ctl = nil
        s?.onEvent = nil; s?.stopSource()
        /* 异步收尾：hb_rd_free/hb_session_free 在工作线程汇合，
         * 不阻塞 UI（linux kill_thread）。 */
        if r != nil || s != nil {
            DispatchQueue.global(qos: .userInitiated).async {
                if let r { r.close(); r.free_() }
                if let s { s.close(); s.free_() }
            }
        }
        super.kill()
    }
}

extension DesktopTab {
    private var clipboardIsActive: Bool {
        if let key = remoteAppWindows?.keyWindow { return key.attachedSheet == nil }
        if let popoutWindow { return popoutWindow.isKeyWindow && popoutWindow.attachedSheet == nil }
        guard let window = view.window as? MainWindow, window.isKeyWindow,
              window.tabs.indices.contains(window.selTab), window.tabs[window.selTab] === self else { return false }
        return window.attachedSheet == nil
    }
    private func refreshRemoteControls() {
        resolutionButton.dropdownOpen = activeRemoteMenuButton === resolutionButton
        clipboardButton.dropdownOpen = activeRemoteMenuButton === clipboardButton
        viewButton.dropdownOpen = activeRemoteMenuButton === viewButton
        if let button = railSwitcher?.viewButton {
            button.dropdownOpen = activeRemoteMenuButton === button
            button.mode = activeRemoteMenuButton === button ? .menuOpen : .plain
        }
        refreshResolutionTitle()
        resolutionButton.mode = activeRemoteMenuButton === resolutionButton ? .menuOpen : .plain
        clipboardButton.setContent(L("转发"),icon:"clipboard"); clipboardButton.mode = activeRemoteMenuButton === clipboardButton ? .menuOpen : .plain
        clipboardButton.toolTip = remoteSettings.clipboard.label
        viewButton.setContent(L("视图"),icon:"focus"); viewButton.mode = activeRemoteMenuButton === viewButton ? .menuOpen : .plain
        let floating = popoutWindow != nil
        pinButton.isHidden = !floating; pinButton.usesFloatingMetrics = floating
        pinButton.setContent(remoteSettings.toolbarPinned ? L("置顶") : L("自动隐藏"),icon:remoteSettings.toolbarPinned ? "pin" : "pinOff")
        pinButton.mode = remoteSettings.toolbarPinned ? .pinned : .plain
        pinButton.toolTip = remoteSettings.toolbarPinned ? L("悬浮条已置顶，点击自动隐藏") : L("自动隐藏，鼠标移至顶部唤出；点击置顶")
        pinButton.state = remoteSettings.toolbarPinned ? .on : .off
        pinButton.setAccessibilityValue(remoteSettings.toolbarPinned ? 1 : 0)
        floatingToolbar?.setPinned(remoteSettings.toolbarPinned)
        for button in barActions.arrangedSubviews.compactMap({ $0 as? TBtn }) { button.usesFloatingMetrics = floating }
        fullscreenButton.setContent(remoteAppActive ? L("退出融合") : floating ? L("退出全屏") : independentWindow ? L("收回") : L("断开"),icon:floating ? "shrink" : "x")
        fullscreenButton.mode = floating ? .fullscreenExit : .plain
        barHeight.constant = floating ? ceil(max(barLabels.fittingSize.height,barActions.fittingSize.height))+12 : 41
        layoutFloatingToolbar()
        if canvas != nil { updateFrameSurface() }
    }
    private func refreshPopoutPlaceholder() {
        let resolution: String
        if canvas.fbW>0 && canvas.fbH>0 { resolution="\(canvas.fbW)×\(canvas.fbH)" }
        else if remoteSettings.resolution=="custom" { resolution="\(remoteSettings.customWidth)×\(remoteSettings.customHeight)" }
        else { resolution=remoteSettings.resolutionLabel }
        remotePlaceholder?.update(host:hname,resolution:resolution,depth:remoteSettings.colorDepth)
    }
    @discardableResult
    func applyRemoteSettings(_ settings:RemoteDesktopSettings, notify: Bool = false) -> Bool {
        guard !dead, settings.isValid else { return false }
        guard !remoteAppActive || settings.colorDepth == remoteSettings.colorDepth else { return false }
        let reconnect = remoteSettings.colorDepth != settings.colorDepth && (connected || everConnected || onboarding?.phase == .failed)
        let upload = !remoteSettings.clipboard.sends && settings.clipboard.sends
        let metadataChanged = remoteSettings != settings
        if remoteSettings.videoMode != settings.videoMode, rd?.pairPanel?.bound == true {
            rd?.pairPanel?.close()
        }
        remoteSettings = settings; settingsLoaded = true
        if metadataChanged { SessionLayoutEvents.changed() }
        rd?.setClipboard(settings.clipboard); rd?.setAudio(settings.audio && proto == "rdp")
        if !settings.clipboard.receives { rdpRemoteFiles.invalidate() }
        refreshRemoteControls()
        if reconnect {
            stage(5,L("正在重新连接以应用色深设置")," ")
            reconnectNow()
        } else { scheduleRemoteResize() }
        if upload {
            if proto == "rdp" { rdpFiles.permitExplicitTextForwarding();textClipboardReplacesFiles=true }
            lastRemoteClip = "";maybeSendClipboard()
        }
        return true
    }
    @discardableResult
    func saveRemoteDefaults() -> Bool {
        guard !dead, let vault = Vault.shared.vault, let object = Vault.shared.get(hostId) else { return false }
        defer { hb_obj_free(object) }
        guard !hb_obj_tombstone(object), remoteSettings.isValid else { return false }
        remoteSettings.write(object)
        return hb_vault_put(vault,object) == HB_OK
    }
    private func scheduleBackingLayout() {
        backingWork?.cancel(); backingWork = nil
        guard let window = canvas.window else { return }
        let work = DispatchWorkItem { [weak self,weak window] in
            guard let self,let window,!self.dead,self.canvas.window === window else { return }
            self.backingWork = nil; self.layoutCanvas(); self.refreshResolutionTitle()
        }
        backingWork = work
        // AppKit is still mounting/reparenting this view during its callback.
        // Settle the new window before laying out scrollbars and floating chrome.
        DispatchQueue.main.async(execute:work)
    }
    private func remoteLayout(width:CGFloat,height:CGFloat) -> RemoteDesktopLayout {
        RemoteDesktopLayout(settings:remoteSettings,width:Double(width),height:Double(height),
            backingScale:Double(canvas?.window?.backingScaleFactor ?? view.window?.backingScaleFactor ?? 1),rdp:proto == "rdp")
    }
    private func scheduleRemoteResize() {
        guard connected, !dead, !remoteAppActive, let scroll else { return }
        let size = remoteLayout(width:scroll.contentSize.width,height:scroll.contentSize.height)
        guard requestedSize != size else { return }
        resizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.dead, self.connected else { return }
            self.requestedSize = size; self.rd?.requestSize(size.width,size.height,desktopScale:size.desktopScale,deviceScale:size.deviceScale)
        }
        resizeWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:work)
    }
    @objc private func toggleRemoteAudio() {
        guard proto == "rdp" else { return }
        var settings = remoteSettings; settings.audio.toggle(); _ = applyRemoteSettings(settings)
    }
    @objc private func showRemoteSettings() {
        if remoteAppActive { configureRemoteApp(); return }
        guard !dead, settingsModal == nil else { return }
        let modal = HModal(title:String(format:L("显示与转发 · %@"),hname),icon:"sliders",iconSize:13)
        let editor = RemoteSettingsEditor(session:true); editor.fill(remoteSettings,vnc:proto == "vnc")
        modal.addBody(editor)
        let height = editor.heightAnchor.constraint(equalToConstant:editor.requiredHeight); height.isActive = true
        modal.addBody(vHintBox(L("设置应用于当前会话；色深调整会重新连接。分辨率需服务器支持，未支持时保留原画面并缩放适应。保存为主机默认后沿用正常 E2EE 同步。")))
        let save = modal.addFootBtn(L("存为主机默认"),id:"rd-save-defaults",onClick: { [weak self,weak modal] in
            guard let self, let modal else { return }
            if self.saveRemoteDefaults() {
                // The success receipt must outlive the sheet and reflect the
                // actual Vault write, not imply a completed server sync.
                modal.dismiss(true) { [weak self] in
                    guard let self, !self.dead else { return }
                    OperationFeedback.info(String(format: L("已将当前显示与转发配置保存为 %@ 的默认值"), self.hname), in: self.desktopView)
                }
            } else { OperationFeedback.info(L("无法保存远程桌面设置，请重试"),in:modal,kind:.err) }
        })
        modal.moveFooterActionToLeading(save)
        let done = modal.addFootBtn(L("完成"),style:.primary,accept:true,id:"rd-settings-done")
        editor.onChange = { [weak self,weak save,weak done] value in
            save?.isEnabled = value != nil; done?.isEnabled = value != nil
            if let value { _ = self?.applyRemoteSettings(value) }
        }
        editor.onResize = { [weak editor,weak modal] in height.constant = editor?.requiredHeight ?? 146; modal?.refitToContent() }
        settingsModal = modal; floatingToolbar?.setLocked(true)
        modal.present(kind:"rd-settings",in:popoutWindow ?? view.window) { [weak self] _ in
            self?.settingsModal = nil; self?.floatingToolbar?.setLocked(false)
            if let self { self.canvas.window?.makeFirstResponder(self.canvas) }
        }
    }
    @objc private func toggleRemoteFullscreen() {
        if let popoutWindow { popoutWindow.returnToTab() }
        else if connected { moveToPopout() }
    }
    @objc private func endRemotePresentation() {
        if remoteAppActive { exitRemoteApp() }
        else if let popoutWindow { popoutWindow.returnToTab() }
        else if independentWindow { returnToEmbeddedWindow() }
        else { discClose() }
    }
    func moveToPopout(present:Bool = true) {
        guard !dead, popoutWindow == nil, connected || !present, settingsModal == nil else { return }
        let window = RemoteDesktopWindow(screen:view.window?.screen ?? NSScreen.main,title:hname)
        popoutOwner = view.window as? MainWindow
        let placeholder = RdPopoutPlaceholder { [weak window] in window?.returnToTab() }
        placeholder.translatesAutoresizingMaskIntoConstraints = false;view.addSubview(placeholder)
        NSLayoutConstraint.activate([placeholder.leadingAnchor.constraint(equalTo:view.leadingAnchor),placeholder.trailingAnchor.constraint(equalTo:view.trailingAnchor),placeholder.topAnchor.constraint(equalTo:view.topAnchor),placeholder.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        remotePlaceholder = placeholder
        refreshPopoutPlaceholder()
        NSLayoutConstraint.deactivate(desktopConstraints); desktopView.removeFromSuperview()
        desktopView.translatesAutoresizingMaskIntoConstraints = true; desktopView.autoresizingMask = [.width,.height]
        normalWrapTop.isActive = false; fullscreenWrapTop.isActive = true
        // The fullscreen shell has its own fixed surface, independent of the
        // normal remote-view background and the selected application skin.
        canvasWrap.layer?.hbBgResolver = { Theme.RGBA(0x0a0e18).color.cgColor }
        NSLayoutConstraint.deactivate(barInsets); remoteBar.removeFromSuperview()
        bannerLbl.isHidden = true;secLbl.isHidden = true;routeLock?.isHidden = true
        fullscreenHost.isHidden = false;fullscreenSeparator.isHidden = false
        barLabels.spacing = 8;barActions.spacing = 8;labelInset.constant = 10;actionInset.constant = -10
        barLine.isHidden = true; remoteBar.layer?.hbBgResolver = { NSColor.clear.cgColor }
        let floating = RdFloatingToolbar(content:remoteBar); floatingToolbar = floating
        floating.onHide = { [weak self] in self?.canvas.window?.makeFirstResponder(self?.canvas) }
        desktopView.addSubview(floating,positioned:.above,relativeTo:canvasWrap)
        window.contentView = desktopView; popoutWindow = window
        SessionLayoutEvents.changed()
        window.onReturn = { [weak self] in self?.restoreFromPopout() }
        window.onEnterFullscreen = { [weak self] in
            guard let self,self.popoutWindow != nil else { return }
            ViewEntrance.show(self.desktopView,duration:0.24,scale:0.985,fromOpacity:0,key:"harbor-remote-fullscreen")
            if let floating = self.floatingToolbar { ViewEntrance.show(floating,duration:0.28,offset:-12,delay:0.04,key:"harbor-remote-bar") }
        }
        refreshRemoteControls()
        if present {
            window.makeKeyAndOrderFront(nil); window.makeFirstResponder(canvas)
            window.toggleFullScreen(nil)
        }
    }
    func restoreFromPopout(activate:Bool = true) {
        guard let window = popoutWindow else { return }
        if VMenu.isOpen(in:window) { VMenu.close() }
        let owner = popoutOwner ?? view.window as? MainWindow
        popoutOwner = nil
        ViewEntrance.cancel(in:desktopView)
        window.onReturn = nil; window.onEnterFullscreen = nil; window.delegate = nil; window.contentView = NSView()
        desktopView.removeFromSuperview(); desktopView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(desktopView); NSLayoutConstraint.activate(desktopConstraints)
        remotePlaceholder?.removeFromSuperview(); remotePlaceholder = nil
        fullscreenWrapTop.isActive = false
        canvasWrap.layer?.hbBgResolver = nil; canvasWrap.layer?.hbBg = "rdBg"
        floatingToolbar?.detachContent(); floatingToolbar = nil
        remoteBar.translatesAutoresizingMaskIntoConstraints = false; desktopView.addSubview(remoteBar)
        // Detaching the toolbar removes anchors to views outside its old
        // superview. Restore the viewport anchor only after that final move.
        NSLayoutConstraint.activate(barInsets + [normalWrapTop])
        bannerLbl.isHidden = false;secLbl.isHidden = false;routeLock?.isHidden = false
        fullscreenHost.isHidden = true;fullscreenSeparator.isHidden = true
        barLabels.spacing = 7;barActions.spacing = 7;labelInset.constant = 14;actionInset.constant = -14
        barLine.isHidden = false; remoteBar.layer?.hbBgResolver = nil; remoteBar.layer?.hbBg = "rdBanner"
        popoutWindow = nil; window.close(); refreshRemoteControls(); layoutCanvas()
        SessionLayoutEvents.changed()
        setWindowImmersed((view.window as? MainWindow)?.isRemoteImmersed == true)
        if activate {
            owner?.selectTab(self)
            view.window?.makeKeyAndOrderFront(nil); view.window?.makeFirstResponder(canvas)
        }
    }
}

enum RemoteMenuKind { case resolution, color, clipboard, display, forwarding, view }
extension DesktopTab {
    private func refreshResolutionTitle() {
        let title: String
        if remoteSettings.resolution == "auto" {
            let prefix = popoutWindow == nil ? L("窗口最大") : L("全屏最大")
            title = prefix + (canvas != nil && canvas.fbW > 0 && canvas.fbH > 0 ? " (\(canvas.fbW)×\(canvas.fbH))" : "…")
        } else {
            let requested = remoteSettings.resolution == "custom" ? "\(remoteSettings.customWidth)×\(remoteSettings.customHeight)" : remoteSettings.resolution.replacingOccurrences(of:"x",with:"×")
            if let canvas,canvas.fbW > 0,canvas.fbH > 0 {
                let actual = "\(canvas.fbW)×\(canvas.fbH)"
                title = actual == requested ? actual : String(format:L("实际 %d×%d · 请求 %@"),canvas.fbW,canvas.fbH,requested)
            } else { title = String(format:L("请求 %@ · 待服务器确认"),requested) }
        }
        resolutionButton.setContent(L("画面"),icon:"monitor")
        let scale = proto == "rdp" ? String(format:L(" · 缩放请求 %d%%"),remoteLayout(width:scroll?.contentSize.width ?? 200,height:scroll?.contentSize.height ?? 200).desktopScale) : ""
        resolutionButton.toolTip = title + " · " + remoteSettings.colorDepthStatus(actual:negotiatedColorDepth) + scale
    }
    @objc private func openResolutionMenu(_ sender:TBtn) { showRemoteMenu(.display,anchor:sender) }
    @objc private func openColorMenu(_ sender:TBtn) { showRemoteMenu(.color,anchor:sender) }
    @objc private func openClipboardMenu(_ sender:TBtn) { showRemoteMenu(.forwarding,anchor:sender) }
    @objc private func openViewMenu(_ sender:TBtn) {
        if let railSwitcher,railSwitcher.showingPanel,sender === railSwitcher.viewButton {
            guard !dead,settingsModal == nil else { return }
            VMenu.close(); railSwitcher.showPanelMenu(remoteMenuEntries(.view))
        } else { showRemoteMenu(.view,anchor:sender) }
    }
    private func showRemoteMenu(_ kind:RemoteMenuKind,anchor:TBtn) {
        guard !dead, settingsModal == nil, let window = anchor.window else { return }
        if activeRemoteMenuButton === anchor, VMenu.isOpen(in:window) { VMenu.close(); return }
        VMenu.close(); activeRemoteMenuButton = anchor; floatingToolbar?.setLocked(true); refreshRemoteControls()
        VMenu.show(anchor:anchor,entries:remoteMenuEntries(kind),style:.remote,toggleWithAnchor:true,onClose:{ [weak self] in
            self?.activeRemoteMenuButton = nil; self?.floatingToolbar?.setLocked(false); self?.refreshRemoteControls()
        })
    }
    func remoteMenuEntries(_ kind:RemoteMenuKind) -> [VMenuEntry] {
        let valid = { [weak self] in self?.dead == false }
        switch kind {
        case .display:
            if remoteAppActive { return [VMenuEntry(L("融合模式使用远端应用窗口尺寸"),header:true),remoteAppOpenMenuEntry(),VMenuEntry(L("配置应用…"),validate:valid) { [weak self] in self?.configureRemoteApp() }] }
            let resolution = remoteMenuEntries(.resolution)
            return [VMenuEntry(resolutionButton.toolTip ?? "",header:true)]
                + Array(resolution.dropLast(2)) + [.separator] + remoteMenuEntries(.color)
                + [.separator,resolution.last!]
        case .forwarding:
            var entries: [VMenuEntry] = []
            if proto == "rdp" {
                entries.append(VMenuEntry(L("声音转发"),icon:"volume",checked:remoteSettings.audio,validate:valid) { [weak self] in self?.toggleRemoteAudio() })
                entries.append(VMenuEntry(L("接收远端剪贴板文件…"),enabled:rdpRemoteFiles.available && remoteSettings.clipboard.receives,icon:"folder",validate:valid) { [weak self] in
                    guard let self else { return };self.rdpRemoteFiles.receiveAll(in:self.canvas.window)
                })
                entries.append(.separator)
            } else {
                entries.append(VMenuEntry(L("剪贴板仅支持纯文本"),header:true))
                entries.append(VMenuEntry(L("远端桌面文件…"),icon:"folder",validate:valid) { [weak self] in self?.showDesktopFiles() })
                entries.append(.separator)
            }
            entries += remoteMenuEntries(.clipboard)
            entries += [.separator,VMenuEntry(L("键盘透传"),checked:passthrough,validate:valid) { [weak self] in self?.performRemoteCommand("pass") }]
            return entries
        case .view:
            var entries = [VMenuEntry(L("Tab 内嵌"),checked:!remoteAppActive && popoutWindow == nil && !independentWindow,validate:valid) { [weak self] in
                    self?.exitRemoteApp(); self?.returnToEmbeddedWindow()
                },
                VMenuEntry(L("独立窗口"),checked:!remoteAppActive && popoutWindow == nil && independentWindow,validate:valid) { [weak self] in
                    guard let self else { return }
                    self.exitRemoteApp()
                    if self.popoutWindow != nil { self.restoreFromPopout() }
                    self.moveToIndependentWindow()
                },
                VMenuEntry(L("独立全屏"),checked:!remoteAppActive && popoutWindow != nil,validate:valid) { [weak self] in
                    guard let self,self.popoutWindow == nil else { return }
                    if self.remoteAppActive { self.exitRemoteApp(); self.restoredPresentation = .fullscreen }
                    else { self.toggleRemoteFullscreen() }
                }]
            if supportsRemoteApp {
                if let session = rd, connected, !viewOnly, !unattendedConnection {
                    if let fallback = session.agentFallback, session.pairPanel?.bound != true {
                        entries.append(VMenuEntry(fallback.label,header:true))
                    }
                    entries.append(VMenuEntry(L("Harbor Agent 配对"),checked:session.agentOffer != nil,validate:valid) { [weak self,weak session] in
                        guard let self, let session, self.rd === session, self.connected,
                              !self.viewOnly, !self.unattendedConnection, !session.exited else { return }
                        if session.pairPanel == nil { session.pairPanel = AgentPairPanel(session,host:self.hostId,rail:self.remoteAppActive) }
                        session.pairPanel?.show()
                    })
                    entries.append(VMenuEntry(session.catalog.waiting ? L("取消接收 Helper 应用列表") : L("接收一次 Helper 应用列表"),
                                              validate:valid) { [weak self, weak session] in
                        guard let self, let session, self.rd === session, self.connected, !self.viewOnly else { return }
                        session.allowCatalog(!session.catalog.waiting)
                    })
                }
                entries.insert(VMenuEntry(L("融合窗口模式…"),enabled:!viewOnly,checked:remoteAppActive,validate:valid) { [weak self] in self?.configureRemoteApp() },at:2)
                if remoteAppActive {
                    entries += [.separator,remoteAppOpenMenuEntry()]
                    if let windows = remoteAppWindows, let entry = windows.entries[windows.active] {
                        entries += [.separator,VMenuEntry(entry.state.title.isEmpty ? L("未命名窗口") : String(entry.state.title.prefix(100)),header:true)]
                        entries += windows.modeMenuEntries(windows.active,generation:entry.generation)
                        if let panel = rd?.pairPanel, panel.source != nil, remoteSettings.videoMode != .native {
                            let id = windows.active, generation = entry.generation
                            let bound = panel.bound
                            let ready = bound || remoteSettings.videoMode == .preferAgent || panel.qualified
                            let title = bound ? L("切回原生 RDP") : ready ? L("使用共享画面") : L("等待编码能力验证")
                            entries.append(VMenuEntry(title,enabled:ready,validate:valid) { [weak self,weak panel,weak windows] in
                                guard let self, let windows, let panel, self.rd?.pairPanel === panel,
                                      self.remoteAppWindows === windows, panel.bound == bound else { return }
                                if bound { panel.close() }
                                else { panel.confirmTarget(windows,id:id,generation:generation,mode:self.remoteSettings.videoMode) }
                            })
                        }
                    }
                    entries.append(VMenuEntry(L("退出融合"),validate:valid) { [weak self] in self?.exitRemoteApp() })
                }
            }
            return entries
        case .resolution:
            let titles = [L("自适应（当前窗口最大）"),L("1280 × 720 (HD)"),L("1440 × 900"),L("1920 × 1080 (Full HD)"),L("2560 × 1440 (2K)")]
            let presets = zip(RemoteDesktopSettings.resolutions.prefix(5),titles).map { key,title in
                VMenuEntry(title,icon:"monitor",checked:remoteSettings.resolution == key,validate:valid) { [weak self] in
                    guard let self else { return }; var value = self.remoteSettings; value.resolution = key; _ = self.applyRemoteSettings(value)
                }
            }
            return [VMenuEntry(L("显示分辨率"),header:true)] + presets + [.separator,
                VMenuEntry(L("自定义分辨率…"),icon:"sliders",checked:remoteSettings.resolution == "custom",badge:remoteSettings.resolution == "custom" ? "\(remoteSettings.customWidth)×\(remoteSettings.customHeight)" : nil,validate:valid) { [weak self] in self?.presentCustomResolution() },.separator,
                VMenuEntry(L("保存为主机默认"),icon:"check",validate:valid) { [weak self] in
                    guard let self else { return }
                    if self.saveRemoteDefaults() { OperationFeedback.info(String(format:L("已将当前显示与转发配置保存为 %@ 的默认值"),self.hname),in:self.desktopView) }
                    else { OperationFeedback.info(L("无法保存远程桌面设置，请重试"),in:self.desktopView,kind:.err) }
                }]
        case .color:
            let titles = [L("真彩色 (32-bit)"),L("增强色 (24-bit)"),L("高彩色 (16-bit)"),L("低带宽 (8-bit)")]
            return [VMenuEntry(remoteSettings.colorDepthStatus(actual:negotiatedColorDepth),header:true)] + zip(RemoteDesktopSettings.depths,titles).filter { proto != "vnc" || $0.0 != 24 }.map { depth,title in
                VMenuEntry(title,checked:remoteSettings.colorDepth == depth,validate:valid) { [weak self] in
                    guard let self else { return }; var value = self.remoteSettings; value.colorDepth = depth; _ = self.applyRemoteSettings(value)
                }
            }
        case .clipboard:
            return [VMenuEntry(L("剪贴板转发方向"),header:true)] + RemoteDesktopSettings.Clipboard.allCases.map { policy in
                VMenuEntry(policy.label,icon:"clipboard",checked:remoteSettings.clipboard == policy,validate:valid) { [weak self] in
                    guard let self else { return }; var value = self.remoteSettings; value.clipboard = policy; _ = self.applyRemoteSettings(value)
                }
            }
        }
    }
    func presentCustomResolution() {
        guard !dead, settingsModal == nil else { return }
        let modal = HModal(title:L("自定义分辨率"),icon:"monitor",width:380)
        let width = NSTextField(string:String(remoteSettings.customWidth)), height = NSTextField(string:String(remoteSettings.customHeight))
        width.setAccessibilityIdentifier("rd-custom-width"); height.setAccessibilityIdentifier("rd-custom-height")
        let row = NSStackView(); row.orientation = .horizontal; row.spacing = 12; row.distribution = .fillEqually
        for (label,field) in [(L("宽度 (px)"),width),(L("高度 (px)"),height)] {
            let column = NSStackView(); column.orientation = .vertical; column.spacing = 5; column.alignment = .leading
            let caption = makeFormLabel(label), box = formField(field)
            column.addArrangedSubview(caption); column.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo:column.widthAnchor).isActive = true; row.addArrangedSubview(column)
        }
        modal.addBody(row)
        let error = vWrappedLabel("",font:.systemFont(ofSize:11.5),token:"red"); error.isHidden = true; modal.addBody(error)
        modal.addFootBtn(L("取消"),accept:false,id:"rd-custom-cancel")
        modal.addFootBtn(L("应用"),style:.primary,accept:true,id:"rd-custom-apply",onClick:{ [weak self,weak modal] in
            guard let self,let modal else { return }
            guard let w = Int(width.stringValue),let h = Int(height.stringValue),(640...5120).contains(w),(480...2880).contains(h) else {
                error.stringValue = L("宽度须为 640–5120，高度须为 480–2880 的整数"); error.isHidden = false; modal.refitToContent(); return
            }
            var value = self.remoteSettings; value.resolution = "custom"; value.customWidth = w; value.customHeight = h
            if self.applyRemoteSettings(value) { modal.dismiss(true) }
        })
        settingsModal = modal; floatingToolbar?.setLocked(true)
        modal.present(kind:"rd-custom-resolution",in:popoutWindow ?? desktopView.window) { [weak self] _ in
            self?.settingsModal = nil; self?.floatingToolbar?.setLocked(false); self?.canvas.window?.makeFirstResponder(self?.canvas)
        }
        width.selectText(nil)
    }
    @objc private func toggleToolbarPin() {
        var value = remoteSettings; value.toolbarPinned.toggle(); _ = applyRemoteSettings(value)
    }
    func remoteCommandState(_ command: String) -> NSControl.StateValue {
        switch command {
        case "readonly": return viewOnly ? .on : .off
        case "fit": return origSize ? .off : .on
        case "pass": return passthrough ? .on : .off
        default: return .off
        }
    }
    func performRemoteCommand(_ command:String) {
        switch command {
        case "cad": menuCad()
        case "win": menuWin()
        case "readonly": let item = NSMenuItem(); item.state = viewOnly ? .on : .off; roToggle(item)
        case "fit": let item = NSMenuItem(); item.state = origSize ? .off : .on; fitToggle(item)
        case "pass": let item = NSMenuItem(); item.state = passthrough ? .on : .off; passToggle(item)
        case "settings": showRemoteSettings()
        default: break
        }
    }
}

extension DesktopTab {
    private var remoteAppFavorites: RemoteAppFavorites? {
        hostId.isEmpty ? nil : RemoteAppFavorites(dataDir:Vault.shared.dataDir,hostID:hostId)
    }
    func configureRemoteApp() {
        guard supportsRemoteApp, !dead, !viewOnly, remoteAppModal == nil, remoteAppLauncher?.modal == nil, settingsModal == nil else { return }
        if popoutWindow != nil { restoreFromPopout() }
        let modal = HModal(title:L("融合窗口模式"),width:560)
        modal.addBody(vWrappedLabel(L("填写远端应用路径或已发布的 RemoteApp 别名。连接并启动会重新建立 RDP 连接；断线后不会自动重复启动。"),font:.systemFont(ofSize:12),token:"text2"))
        let program = NSTextField(), arguments = NSTextField(), directory = NSTextField()
        program.stringValue = remoteAppRequest?.program ?? ""
        arguments.stringValue = remoteAppRequest?.arguments ?? ""
        directory.stringValue = remoteAppRequest?.directory ?? ""
        program.setAccessibilityIdentifier("remote-app-program"); arguments.setAccessibilityIdentifier("remote-app-arguments"); directory.setAccessibilityIdentifier("remote-app-directory")
        let error = vWrappedLabel("",font:.systemFont(ofSize:12),token:"red")
        if let favorites = remoteAppFavorites {
            modal.addBody(RemoteAppFavoritesMenu(favorites,sheet:modal,program:program,arguments:arguments,directory:directory,error:error,windows:remoteAppWindows,session:rd))
        }
        modal.addBody(formLabeledGroup(L("远端应用（必填）"),input:formField(program)))
        modal.addBody(formLabeledGroup(L("启动参数（可选）"),input:formField(arguments)))
        modal.addBody(formLabeledGroup(L("工作目录（可选）"),input:formField(directory)))
        modal.addBody(error)
        var request: RemoteAppLaunchRequest?
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("连接并启动"),style:.primary,accept:true,id:"remote-app-launch")
        modal.permitsDismissal = { [weak self,weak modal] accepted in
            guard accepted else { return true }
            guard let self, !self.dead, self.supportsRemoteApp, !self.viewOnly else { return false }
            request = RemoteAppLaunchRequest(program:program.stringValue,arguments:arguments.stringValue,directory:directory.stringValue)
            guard request != nil else {
                error.stringValue = L("请填写应用；路径或目录最多 4096 字节，参数最多 8192 字节，不能包含控制字符。")
                modal?.refitToContent(); return false
            }
            return true
        }
        remoteAppModal = modal
        modal.present(kind:"remote-app-launch",in:view.window) { [weak self] accepted in
            guard let self else { return }; self.remoteAppModal = nil
            guard accepted, let request, !self.dead, !self.viewOnly else { return }
            if self.remoteAppRequest != request { self.stopShortcut() }
            self.remoteAppRequest = request; self.remoteAppFailure = nil
            self.remoteAppFallbackReason = nil
            self.remoteAppStatus = L("正在协商 RemoteApp…")
            self.reconnectNow(); self.refreshRemoteControls()
        }
    }
    func exitRemoteApp() {
        guard remoteAppActive, !dead else { return }
        remoteAppModal?.dismiss(false); remoteAppModal = nil
        remoteAppLauncher?.invalidate(); remoteAppLauncher = nil
        remoteAppRequest = nil; remoteAppFailure = nil
        stopShortcut()
        remoteAppWindows?.invalidate(); remoteAppWindows = nil
        remoteAppPanel?.removeFromSuperview(); remoteAppPanel = nil; remoteAppStatusField = nil; remoteAppLaunchButton = nil
        scroll.isHidden = false; frameSurface.isHidden = false
        reconnectNow(); refreshRemoteControls()
    }
    private func applyRemoteAppFallback(_ reason: RemoteAppFallbackReason) {
        guard remoteAppActive, !dead else { return }
        remoteAppFallbackReason = reason
        exitRemoteApp()
        restoredPresentation = .window
        SessionLayoutEvents.changed()
        onboarding?.remoteLog(reason.message,glyph:"monitor")
        refreshCapabilities()
    }
    private func installRemoteAppPanel() {
        guard remoteAppPanel == nil, let canvasWrap else { refreshRemoteAppStatus(); return }
        let panel = NSView(); panel.wantsLayer = true; panel.layer?.hbBg = "rdBg"
        panel.translatesAutoresizingMaskIntoConstraints = false; canvasWrap.addSubview(panel,positioned:.below,relativeTo:dim)
        panel.setAccessibilityIdentifier("remote-app-panel")
        NSLayoutConstraint.activate([panel.leadingAnchor.constraint(equalTo:canvasWrap.leadingAnchor),panel.trailingAnchor.constraint(equalTo:canvasWrap.trailingAnchor),panel.topAnchor.constraint(equalTo:canvasWrap.topAnchor),panel.bottomAnchor.constraint(equalTo:canvasWrap.bottomAnchor)])
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(stack)
        let switcher = RailSwitcherBar(frame:.zero)
        switcher.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(switcher); railSwitcher = switcher
        switcher.viewButton.target = self; switcher.viewButton.action = #selector(openViewMenu(_:))
        switcher.configureButton.target = self; switcher.configureButton.action = #selector(configureRemoteAppAction)
        switcher.exitButton.target = self; switcher.exitButton.action = #selector(exitRemoteAppAction)
        NSLayoutConstraint.activate([switcher.topAnchor.constraint(equalTo:panel.topAnchor,constant:12),
            switcher.leadingAnchor.constraint(equalTo:panel.leadingAnchor),switcher.trailingAnchor.constraint(equalTo:panel.trailingAnchor),
            switcher.heightAnchor.constraint(equalToConstant:38)])
        let status = vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2"); status.alignment = .center
        status.setAccessibilityIdentifier("remote-app-status"); stack.addArrangedSubview(status); remoteAppStatusField = status
        let launch = TBtn(L("打开应用…"),icon:"plus",sm:true); launch.target = self; launch.action = #selector(openRemoteApp)
        launch.setAccessibilityIdentifier("remote-app-add"); stack.addArrangedSubview(launch); remoteAppLaunchButton = launch
        let apps = TBtn(L("应用窗口"),icon:"extWin",sm:true); apps.target = self; apps.action = #selector(showRemoteAppWindows(_:))
        apps.setAccessibilityIdentifier("remote-app-windows"); stack.addArrangedSubview(apps)
        let policy = TBtn(L("RAIL 白名单引导…"),icon:"shield",sm:true); policy.target = self; policy.action = #selector(showRemoteAppPolicy)
        stack.addArrangedSubview(policy)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo:panel.centerXAnchor),stack.centerYAnchor.constraint(equalTo:panel.centerYAnchor),stack.leadingAnchor.constraint(greaterThanOrEqualTo:panel.leadingAnchor,constant:24),stack.trailingAnchor.constraint(lessThanOrEqualTo:panel.trailingAnchor,constant:-24),status.widthAnchor.constraint(lessThanOrEqualToConstant:480)])
        remoteAppPanel = panel; scroll.isHidden = true; frameSurface.isHidden = true
        refreshRemoteAppStatus()
    }
    @objc private func configureRemoteAppAction() {
        if railSwitcher?.showingPanel == true { view.window?.makeKeyAndOrderFront(nil) }
        configureRemoteApp()
    }
    @objc private func openRemoteApp() {
        guard !dead, remoteAppModal == nil, settingsModal == nil else { return }
        if railSwitcher?.showingPanel == true { view.window?.makeKeyAndOrderFront(nil) }
        remoteAppLauncher?.present(in:view.window)
    }
    private func remoteAppOpenMenuEntry() -> VMenuEntry {
        VMenuEntry(L("打开应用…"),enabled:remoteAppLauncher?.canLaunch == true,icon:"plus",validate:{ [weak self] in self?.remoteAppLauncher?.canLaunch == true }) { [weak self] in self?.openRemoteApp() }
    }
    @objc private func exitRemoteAppAction() { exitRemoteApp() }
    @objc private func showRemoteAppWindows(_ sender: NSView) {
        guard let windows = remoteAppWindows else { return }
        let items = windows.windowMenuEntries()
        VMenu.show(anchor:sender,entries:items.isEmpty ? [VMenuEntry(L("等待远端应用窗口…"),header:true)] : items,style:.remote)
    }
    func receiveRemoteAppStatus(_ event: hb_rd_event) {
        // Surface frames are already consumed by RemoteAppWindows. Never rebuild
        // session controls or enumerate the window list on a video frame.
        guard remoteAppActive,event.code != Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue) else { return }
        if event.id != 0, event.code == Int32(HB_RD_RAIL_APP_STARTED.rawValue) || event.code == Int32(HB_RD_RAIL_EXEC_FAILED.rawValue) {
            if let launcher = remoteAppLauncher, launcher.pendingID == event.id {
                launcher.receive(event)
                if launcher.pendingID == nil {
                    remoteAppWindows?.additionalLaunchFinished(accepted:event.code == Int32(HB_RD_RAIL_APP_STARTED.rawValue))
                }
            }
            return
        }
        switch event.code {
        case Int32(HB_RD_RAIL_NEGOTIATED.rawValue): remoteAppStatus = L("已收到 RAIL 协商；等待桌面就绪")
        case Int32(HB_RD_RAIL_READY.rawValue): remoteAppStatus = L("RAIL 已就绪；等待启动回执")
        case Int32(HB_RD_RAIL_APP_STARTED.rawValue):
            remoteAppWindows?.launchAccepted()
            remoteAppStatus = L("服务端已接受启动；等待窗口信息")
        case Int32(HB_RD_RAIL_WINDOW.rawValue):
            if remoteAppFailure == nil { remoteAppStatus = L("已收到远端窗口信息") }
        case Int32(HB_RD_RAIL_EXEC_FAILED.rawValue), Int32(HB_RD_RAIL_UNAVAILABLE.rawValue):
            stopShortcut()
            remoteAppFailure = event.text.str
            switch remoteAppFailure {
            case "not_in_allowlist":
                remoteAppStatus = L("应用不在远端 RAIL 白名单中，请查看白名单引导。")
                if remoteAppModal == nil, view.window?.isKeyWindow == true, !view.isHiddenOrHasHiddenAncestor { showRemoteAppPolicy() }
            case "file_not_found": remoteAppStatus = L("远端找不到应用，请检查应用路径或发布别名。")
            case "session_locked": remoteAppStatus = L("远端会话已锁定，请先恢复可操作桌面。")
            case "desktop_not_ready": remoteAppStatus = L("远端没有完成桌面就绪，尚未发送应用启动请求。")
            default: remoteAppStatus = L("RemoteApp 当前不可用；可退出融合返回整桌，或检查配置后手动重试。")
            }
        case Int32(HB_RD_RAIL_CLEARED.rawValue):
            if remoteAppFailure == nil { remoteAppStatus = L("远端窗口已清除；等待会话更新") }
        default: break
        }
        refreshRemoteAppStatus()
    }
    private func refreshRemoteAppStatus() {
        railSwitcher?.update(host:hname,windows:remoteAppWindows,viewOnly:viewOnly)
        let count = remoteAppWindows?.entries.count ?? 0
        remoteAppStatusField?.stringValue = [remoteAppStatus,remoteAppLauncher?.status,String(format:L("%d 个远端窗口"),count)].compactMap { $0 }.joined(separator:"\n")
        remoteAppLaunchButton?.isEnabled = remoteAppLauncher?.canLaunch == true
    }
    @objc private func showRemoteAppPolicy() {
        guard remoteAppActive, !dead, remoteAppModal == nil, remoteAppLauncher?.modal == nil else { return }
        let modal = HModal(title:L("RAIL 白名单引导"),width:560)
        if let program = remoteAppLauncher?.deniedProgram ?? remoteAppRequest?.program {
            let target = NSTextField(labelWithString:program)
            target.lineBreakMode = .byTruncatingMiddle
            target.toolTip = program
            target.isSelectable = true
            modal.addBody(target)
        }
        modal.addBody(vWrappedLabel(L("仅适用于已部署 RDS 集合的服务器。管理员在连接代理的 PowerShell 中核对集合、别名和程序路径，确认后发布单个应用。未部署集合时可使用 Harbor Helper 逐项发布，或返回完整桌面。"),font:.systemFont(ofSize:12),token:"text2"))
        let command = RemoteAppPolicy.allowListCommand
        let text = NSTextField(wrappingLabelWithString:command); text.isSelectable = true; modal.addBody(text)
        modal.addFootBtn(L("关闭"),accept:false)
        modal.addFootBtn(L("复制命令"),style:.primary,accept:false,id:"remote-app-policy-copy",onClick:{
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command,forType:.string)
        })
        remoteAppModal = modal
        modal.present(kind:"remote-app-policy",in:view.window) { [weak self] _ in self?.remoteAppModal = nil }
    }
}

enum RemoteAppPolicy {
    static let allowListCommand = """
    & {
      $collection = Read-Host 'RDS collection'
      $alias = Read-Host 'RemoteApp alias'
      $path = Read-Host 'Full path to executable'
      if (!$collection.Trim() -or !$alias.Trim() -or !$path.Trim()) { return }
      if ((Read-Host "Publish $path as $alias in $collection? Type YES") -ceq 'YES') {
        New-RDRemoteApp -CollectionName $collection -Alias $alias -DisplayName $alias -FilePath $path -CommandLineSetting DoNotAllow
      }
    }
    """
}
