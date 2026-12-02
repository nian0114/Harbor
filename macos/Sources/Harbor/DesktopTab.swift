import AppKit
import CHarbor
import HarborKit

/// The framebuffer may stop producing events while disconnected. Fit it after
/// the viewport's final layout, rather than waiting for another remote frame.
final class RdViewportScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    override func layout() { super.layout(); onLayout?() }
}

/// 帧缓冲画布（linux RdCanvas）：BGRX 位图上下文 + 损坏区增量拷贝，
/// fit=缩放适应 / orig=1:1（超出可滚）。呈现由 AppKit 按显示率合并。
final class RdCanvasView: NSView {
    /// 借用（page 拥有；detach 后置 nil）
    weak var sess: RdSession?
    private(set) var fbW = 0, fbH = 0
    private var ctx: CGContext?
    private var buf: UnsafeMutableRawPointer?
    private var bufSize = 0
    var orig = false { didSet { needsDisplay = true } }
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
    var onModifiersChanged: ((NSEvent.ModifierFlags) -> Void)?
    var onEscape: (() -> Bool)?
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

    override init(frame: NSRect) {
        super.init(frame: frame)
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
        onPresentationChange?()
    }

    /// 当前绘制矩形（几何同源 RdKit）。
    func drawRect() -> (x: Double, y: Double, w: Double, h: Double) {
        RdKit.drawRect(availW: Double(bounds.width),
                       availH: Double(bounds.height),
                       fbW: fbW, fbH: fbH, orig: orig)
    }
    /// 控件点 → fb 点（letterbox 外 nil）
    func fbPoint(_ p: NSPoint) -> (Int, Int)? {
        guard let m = RdKit.mapPoint(x: Double(p.x), y: Double(p.y),
                                     rect: drawRect(),
                                     fbW: fbW, fbH: fbH)
        else { return nil }
        return (Int(m.fx), Int(m.fy))
    }

    /// FRAME 事件：只把损坏区从 core fb 拷进位图上下文。
    private var needFull = true
    func frame(damaged r: NSRect?) {
        guard let f = sess?.lockFb() else { sess = nil; return }
        if f.w != fbW || f.h != fbH { allocBuf(w: f.w, h: f.h) }
        if let buf {
            let dmg = needFull ? nil : r
            needFull = false
            let bpp = 4
            let myStride = fbW * bpp
            if let r = dmg, !r.isNull && !r.isInfinite {
                /* 损坏区按行拷贝（r 为 fb 坐标） */
                let x0 = max(0, Int(r.origin.x))
                let y0 = max(0, Int(r.origin.y))
                let x1 = min(fbW, Int(r.origin.x + r.size.width + 0.5))
                let y1 = min(fbH, Int(r.origin.y + r.size.height + 0.5))
                if x1 > x0 && y1 > y0 {
                    for y in y0..<y1 {
                        memcpy(buf + y * myStride + x0 * bpp,
                               f.px + y * f.stride + x0 * bpp,
                               (x1 - x0) * bpp)
                    }
                }
            } else {
                for y in 0..<fbH {
                    memcpy(buf + y * myStride, f.px + y * f.stride,
                           fbW * bpp)
                }
            }
        }
        sess?.unlockFb()
        needsDisplay = true
    }
    /// 远端尺寸变化。
    func setSize(_ w: Int, _ h: Int) {
        if w != fbW || h != fbH { allocBuf(w: w, h: h) }
        needsDisplay = true
        onPresentationChange?()
    }
    func detach() {
        sess = nil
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
        ctx = CGContext(data: buf, width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: w * 4, space: CGColorSpace(name:
                            CGColorSpace.sRGB)!, bitmapInfo: RdKit.fbBitmapInfo)
    }

    override func draw(_ dirty: NSRect) {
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
    private func press(_ e: NSEvent, bit: UInt32) {
        window?.makeFirstResponder(self)
        btnMask |= bit
        if let (x, y) = pt(e) { emit(.pointer(x: x, y: y, mask: btnMask)) }
    }
    private func release(_ e: NSEvent, bit: UInt32) {
        btnMask &= ~bit
        if let (x, y) = pt(e) ?? (fbPoint(lastPos)) {
            emit(.pointer(x: x, y: y, mask: btnMask))
        }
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
        if let (x, y) = pt(e) { emit(.pointer(x: x, y: y, mask: btnMask)) }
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
    var passthrough = false
    private var modsDown = NSEvent.ModifierFlags()
    /// 按下中的 keyCode → keysym（linux keys 表：up 必须复用
    /// down 时的 keyval——Shift 中途松开不改 keysym，防卡键）。
    private var downSyms: [UInt16: UInt32] = [:]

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
    override func resignFirstResponder() -> Bool {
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
        emit(.releaseAll)
        return super.resignFirstResponder()
    }
    override func resetCursorRects() {
        if let c = remoteCursor {
            addCursorRect(bounds, cursor: c)
        } else {
            addCursorRect(bounds, cursor: .arrow)
        }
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
    override var referencedHostIDs: Set<String> { [hostId] }
    override var sessionListState: SessionListState {
        if connected { return .ready }
        if boTimer != nil { return .reconnecting }
        if stageErrCard?.isHidden == false { return .failed }
        return .connecting
    }
    override var sessionListDetail: String {
        if connected { return useTunnel ? L("远程桌面 · 隧道已建立") : L("远程桌面 · 直连") }
        if sessionListState == .connecting && useTunnel { return L("建立 SSH 隧道…") }
        return sessionListState.label
    }
    override var sessionListIcon: String { proto }
    private let hostId: String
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
    private var settingsLoaded = false
    private(set) var popoutWindow: RemoteDesktopWindow?
    private weak var popoutOwner: MainWindow?
    private var desktopConstraints: [NSLayoutConstraint] = []
    private var remotePlaceholder: NSView?
    private var settingsModal: HModal?
    private var resizeWork: DispatchWorkItem?
    private var requestedSize: (Int,Int)?
    private var remoteBar: NSView!
    private var barLabels: NSStackView!, barActions: NSStackView!, barLine: NSView!
    private let fullscreenName = NSTextField(labelWithString: "")
    private let fullscreenHost = NSStackView(),fullscreenSeparator = NSView()
    private weak var routeLock: NSImageView?
    private var barHeight: NSLayoutConstraint!,labelInset: NSLayoutConstraint!,actionInset: NSLayoutConstraint!
    private var floatingToolbar: RdFloatingToolbar?
    private let remoteStatusBadge = RdStatusBadge()
    private var barInsets: [NSLayoutConstraint] = []
    private var normalWrapTop: NSLayoutConstraint!, fullscreenWrapTop: NSLayoutConstraint!
    private var scrollInsets: [NSLayoutConstraint] = []
    private let resolutionButton = TBtn("",icon:"monitor",sm:true,remoteToolbar:true)
    private let depthButton = TBtn("",sm:true,remoteToolbar:true)
    private let audioButton = TBtn("",icon:"volume",sm:true,remoteToolbar:true)
    private let clipboardButton = TBtn("",icon:"clipboard",sm:true,remoteToolbar:true)
    private let fullscreenButton = TBtn("",icon:"focus",sm:true,remoteToolbar:true)
    private let settingsButton = TBtn("",icon:"sliders",sm:true,remoteToolbar:true)

    private var rd: RdSession?
    private var ctl: ConnCtl?
    private var tunSess: Session?
    private var connected = false { didSet { remoteStatusBadge.isHidden = !connected } }
    private var everConnected = false
    private var gen = 1
    private var boK = 0, countdown = 0
    private var boTimer: Timer?
    private static let boTab = [1, 2, 5, 10, 30]
    private var connectionLog: ConnectionLog?
    private var lastRemoteClip = ""
    private var dead = false

    // 视图
    private var stageView: NSView?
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
    private var logLabel: NSTextField?
    private var logAttr = NSMutableAttributedString()
    private var dots: [NSTextField] = []
    private var stageErrCard: NSView?
    private var errTitleL: NSTextField?
    private var errDetailL: NSTextField?
    private var subLbl: NSTextField?
    private static var stages: [String] { [L("解析"), "TCP", L("密钥交换"),
                                           L("认证"), L("隧道"), L("桌面")] }

    init(hostId: String, title: String) {
        self.hostId = hostId
        if let o = Vault.shared.get(hostId) {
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
    private var asksForCredentials:Bool {
        guard let object = Vault.shared.get(hostId) else { return false }
        defer { hb_obj_free(object) }
        return hb_obj_get_str(object,"auth").str == "ask"
    }
    private func startRd(_ host: String, _ port: Int) {
        var o = hb_rd_opts()
        var allocs: [UnsafeMutablePointer<CChar>] = []
        func cs(_ s: String?) -> UnsafePointer<CChar>? {
            guard let s, !s.isEmpty else { return nil }
            let p = strdup(s)!; allocs.append(p)
            return UnsafePointer(p)
        }
        let sec = asksForCredentials ? nil : Vault.shared.secretC(hostId, "password")
        o.proto = proto == "rdp" ? HB_RD_RDP : HB_RD_VNC
        o.host = cs(host)
        o.port = Int32(port)
        o.user = cs(huser)
        o.domain = cs(hdomain)
        if let sec, strlen(sec) > 0 { o.password = UnsafePointer(sec) }
        activeQuality = quality
        o.quality = hb_rd_quality(rawValue: UInt32(quality))
        o.view_only = viewOnly
        o.connect_timeout_s = 15
        o.color_depth = Int32(remoteSettings.colorDepth)
        o.audio = remoteSettings.audio && proto == "rdp"
        o.clipboard = remoteSettings.clipboard.core
        // Hidden connection chrome has not laid out its scroll view yet.
        // Negotiate against the mounted tab, never an accidental 200×200 fallback.
        let initialWidth = scroll.contentSize.width >= 200 ? scroll.contentSize.width : max(view.bounds.width,view.window?.contentView?.bounds.width ?? 0)
        let initialHeight = scroll.contentSize.height >= 200 ? scroll.contentSize.height : max(200,view.bounds.height-40)
        let dimensions = remoteSettings.dimensions(width:Int(initialWidth),height:Int(initialHeight))
        o.width = Int32(dimensions.0); o.height = Int32(dimensions.1)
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
        if let sec { memset(sec, 0, strlen(sec)); hb_secret_free(sec) }
        allocs.forEach { free($0) }
        guard r.rd != nil else {
            showError(L("无法创建远程桌面会话"), nil)
            return
        }
        rd = r
        r.setAudio(remoteSettings.audio && proto == "rdp")
        r.onEvent = { [weak self,weak r] ev in guard let self, let r, self.rd === r, !self.dead else { return }; self.rdEv(ev) }
        canvas?.sess = r
        canvas?.frame(damaged: nil)
    }

    // ---------- 隧道（linux ConnCtl FORWARD 段） ----------
    private func startTunnel() {
        if ctl == nil {
            let c = ConnCtl(mode: .forward, hostId: viaId,
                            window: popoutWindow ?? view.window)
            c.delegate = self
            ctl = c
        } else {
            ctl?.hostId = viaId
            ctl?.window = popoutWindow ?? view.window
        }
        ctl?.setForward(HB_PF_LOCAL,
            bindAddr: "127.0.0.1", bindPort: 0,
            destAddr: viaSame ? "127.0.0.1" : haddr,
            destPort: Int32(hport))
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
    func connConnected(_ c: ConnCtl) {}
    func connFailed(_ c: ConnCtl, code: Int, title: String,
                    details: String?) {
        showError(title, details?.isEmpty == false ? details
                                                 : L("连接失败"))
    }
    func connDisconnected(_ c: ConnCtl) {
        dlogFinish("error", "SSH tunnel disconnected")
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
        gen += 1
        forceCloseOwnAlert()
        if !isReconn { stageReset() }
        clearErr()
        let desk = everConnected && isReconn
        stageView?.isHidden = desk
        desktopView?.isHidden = !desk
        statusDot = Theme.dotPend
        guard loadHost() else { return }
        dlogStart()
        subLbl?.stringValue = useTunnel
            ? "\(proto.uppercased()) · \(L("经由 SSH 隧道"))"
            : proto.uppercased()
        if !useTunnel {
            stage(0, String(format: L("正在连接 %@:%d…"),
                            haddr, hport), " ")
            startRd(haddr, hport)
            return
        }
        startTunnel()
    }

    // ---------- rd 事件（linux rd_ev_one） ----------
    private func rdEv(_ ev: hb_rd_event) {
        switch ev.type {
        case HB_RD_EV_STAGE:
            stage(5, ev.text.str, " ")
        case HB_RD_EV_CONNECTED:
            connected = true; everConnected = true
            boK = 0; stopBackoff(); hideDisc()
            stageView?.isHidden = true; desktopView?.isHidden = false
            refreshCapabilities()
            canvas?.sess = rd
            canvas?.setSize(Int(ev.w), Int(ev.h))
            layoutCanvas()
            connectionLog?.connected()
            statusDot = Theme.dotOk
            view.window?.makeFirstResponder(canvas)
        case HB_RD_EV_RESIZE:
            canvas?.setSize(Int(ev.w), Int(ev.h))
            layoutCanvas()
        case HB_RD_EV_FRAME:
            canvas?.frame(damaged: ev.w > 0 || ev.h > 0
                ? NSRect(x: Double(ev.x), y: Double(ev.y),
                         width: Double(ev.w), height: Double(ev.h))
                : nil)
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
                }
            }
        case HB_RD_EV_CLIPBOARD:
            if remoteSettings.clipboard.receives, clipboardIsActive, let t = ev.text {
                lastRemoteClip = t.str
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(t.str, forType: .string)
            }
        case HB_RD_EV_CERT:
            showCert(Int(ev.code), ev.text.str, ev.text2.str)
        case HB_RD_EV_PROMPT:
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
        switch code {
        case Int(HB_RD_ERR_DISCONNECTED.rawValue):
            if everConnected { startBackoff() }
            else { showError(L("连接中断"), nil) }
        case Int(HB_RD_ERR_AUTH.rawValue):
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
        let rdp = proto == "rdp"
        let a = NSAlert()
        a.messageText = rdp ? L("RDP 凭据") : L("VNC 密码")
        a.informativeText = text.isEmpty
            ? (rdp ? L("远程桌面需要登录凭据")
                   : L("服务器要求 VNC 密码")) : text
        a.addButton(withTitle: L("连接"))
        a.addButton(withTitle: L("取消"))
        let userF = NSTextField(frame: .zero)
        let pwF = NSSecureTextField(frame: .zero)
        let domF = NSTextField(frame: .zero)
        let saveCk = NSButton(checkboxWithTitle: L("保存到保险库"),
                              target: nil, action: nil)
        let stack = NSStackView()
        stack.orientation = .vertical; stack.spacing = 6
        stack.alignment = .left
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: 260).isActive = true
        if code == 1 {
            stack.addArrangedSubview(NSTextField(
                labelWithString: L("用户名")))
            userF.stringValue = huser
            userF.setAccessibilityIdentifier("rd-prompt-user")
            stack.addArrangedSubview(userF)
        }
        stack.addArrangedSubview(NSTextField(labelWithString: L("密码")))
        pwF.setAccessibilityIdentifier("rd-prompt-pass")
        stack.addArrangedSubview(pwF)
        if code == 1 {
            stack.addArrangedSubview(NSTextField(
                labelWithString: L("域（可空）")))
            domF.stringValue = hdomain
            domF.setAccessibilityIdentifier("rd-prompt-dom")
            stack.addArrangedSubview(domF)
        }
        saveCk.isEnabled = !asksForCredentials
        saveCk.setAccessibilityIdentifier("rd-prompt-save")
        stack.addArrangedSubview(saveCk)
        a.accessoryView = stack
        openAlert = a
        let g = gen
        DialogRegistry.shared.present(alert: a, kind: "rd-prompt",
                                      in: popoutWindow ?? view.window) { [weak self] ok in
            guard let self else { return }
            let u = code == 1 ? userF.stringValue : nil
            let p = pwF.stringValue
            let d = code == 1 ? domF.stringValue : nil
            pwF.stringValue = ""          // 抹掉对话框明文
            self.openAlert = nil
            guard self.gen == g, let rd = self.rd, !self.dead
            else { return }
            if ok {
                rd.promptReply(user: u, password: p, domain: d)
                if saveCk.isEnabled, saveCk.state == .on, !p.isEmpty {
                    let v = Vault.shared
                    v.setSecret(self.hostId, "password", p)
                    if let h = v.get(self.hostId) {
                        if let u, !u.isEmpty {
                            hb_obj_set_str(h, "user", u)
                        }
                        if let d {
                            hb_obj_set_str(h, "domain",
                                d.isEmpty ? nil : d)
                        }
                        v.put(h); hb_obj_free(h)
                    }
                }
            } else {
                rd.promptReply(user: nil, password: nil, domain: nil)
            }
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
        discOv?.isHidden == false && desktopView?.isHidden == false ? reconnectButton : nil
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
        startAttempt(true)
    }

    // ---------- 会话摘除（linux kill_session_async） ----------
    /// 摘走 rd + tunnel session（含对话框应答），后台线程收尾。
    private func detachSession() {
        let r = rd
        rd = nil
        canvas?.detach()
        if let r { r.onEvent = nil; r.stopSource() }
        tunSess = nil
        let s = ctl?.stealSession()
        ctl?.cancel()
        ctl?.delegate = nil; ctl = nil
        s?.onEvent = nil; s?.stopSource()
        if r != nil || s != nil {
            DispatchQueue.global(qos: .userInitiated).async {
                if let r { r.close(); r.free_() }
                if let s { s.close(); s.free_() }
            }
        }
    }

    // ---------- 错误卡（linux show_error → connect view error） ----------
    private func showError(_ t: String, _ detail: String?) {
        if popoutWindow != nil {
            settingsModal?.dismiss(false); settingsModal = nil
            restoreFromPopout()
        }
        stopBackoff()
        dlogFinish("error", detail?.isEmpty == false ? detail : t)
        hideDisc()
        stageView?.isHidden = false
        desktopView?.isHidden = true
        stageErrCard?.isHidden = false
        errTitleL?.stringValue = t
        errDetailL?.stringValue = detail ?? stageLines
        statusDot = Theme.dotErr
    }
    private func clearErr() { stageErrCard?.isHidden = true }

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
            if !viewOnly { rd.pointer(0, 0, 0) }
        }
    }

    // ---------- 剪贴板（linux maybe_send_clipboard） ----------
    private func maybeSendClipboard() {
        guard let rd, connected, !viewOnly, remoteSettings.clipboard.sends, clipboardIsActive else { return }
        /* linux is_active：仅活动 tab 上传本地剪贴板 */
        let pb = NSPasteboard.general
        guard let txt = pb.string(forType: .string),
              txt != lastRemoteClip else { return }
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
        guard let rd else { return }
        for k in RdKit.cad { rd.key(k.keysym, k.kc, true) }
        for k in RdKit.cad.reversed() { rd.key(k.keysym, k.kc, false) }
    }
    private func sendWin() {
        guard let rd else { return }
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
            ? (proto == "rdp" ? L("RDP 已连接") : L("VNC 已连接")) : held.joined(separator: " + ")
        secLbl?.textColor = held.isEmpty ? Theme.dyn("rdBannerFg") : Theme.green.color
        secLbl?.toolTip = L("认证方式与编码未提供协商结果")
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
        viewOnly = s.state != .on
        s.state = viewOnly ? .on : .off
        roPill.isHidden = !viewOnly
    }
    @objc private func fitToggle(_ s: NSMenuItem) {
        origSize = s.state != .on    // 勾选=适应窗口
        s.state = origSize ? .off : .on
        canvas.orig = origSize
        layoutCanvas()
    }
    @objc private func passToggle(_ s: NSMenuItem) {
        passthrough = s.state != .on
        s.state = passthrough ? .on : .off
        canvas.passthrough = passthrough
        passHint.isHidden = !passthrough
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
        stageErrCard?.isHidden = true
        startAttempt(false)
    }
    @objc private func editHost() {
        (view.window as? MainWindow)?.editHostById(hostId)
    }

    // ---------- 视图构建 ----------
    private func stage(_ idx: Int, _ line: String, _ mark: Character) {
        if !line.isEmpty {
            let attr = NSAttributedString(string: (mark == "e" ? "✗ " : "")
                + line + "\n",
                attributes: [.foregroundColor:
                    mark == "e" ? NSColor.systemRed
                                : NSColor.secondaryLabelColor])
            logAttr.append(attr)
            stageLines += line + "\n"
        }
        logLabel?.attributedStringValue = logAttr
        if idx >= 0 && idx < dots.count {
            for i in 0...idx {
                dots[i].stringValue = "●\n" + DesktopTab.stages[i]
            }
        }
    }
    private func stageReset() {
        stageLines = ""; logAttr = NSMutableAttributedString()
        logLabel?.attributedStringValue = logAttr
        for (i, s) in DesktopTab.stages.enumerated() {
            dots[i].stringValue = "○\n" + s
        }
        if let scroll = stageView as? NSScrollView {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private func buildStageView() {
        let stageScroll = NSScrollView()
        stageScroll.setAccessibilityIdentifier("rd-stage-scroll")
        stageScroll.drawsBackground = true
        stageScroll.backgroundColor = Theme.dyn("page")
        stageScroll.hasVerticalScroller = true
        stageScroll.autohidesScrollers = true
        stageScroll.translatesAutoresizingMaskIntoConstraints = false
        let v = FlippedView()
        v.wantsLayer = true
        v.layer?.hbBg = "page"
        v.translatesAutoresizingMaskIntoConstraints = false
        stageScroll.documentView = v
        view.addSubview(stageScroll)
        NSLayoutConstraint.activate([
            stageScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stageScroll.topAnchor.constraint(equalTo: view.topAnchor),
            stageScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: stageScroll.contentView.leadingAnchor),
            v.topAnchor.constraint(equalTo: stageScroll.contentView.topAnchor),
            v.widthAnchor.constraint(equalTo: stageScroll.contentView.widthAnchor),
        ])
        let tile = NSView()
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tile.layer?.backgroundColor = osTile(proto).bg.color.cgColor
        tile.translatesAutoresizingMaskIntoConstraints = false
        let img = NSImageView(image: hbIcon(osTile(proto).icon,
                                            size: 20, tint: .white))
        img.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(img)
        NSLayoutConstraint.activate([
            img.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            img.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 38),
            tile.heightAnchor.constraint(equalToConstant: 38),
        ])
        let nameL = NSTextField(labelWithString: title)
        nameL.font = .boldSystemFont(ofSize: 13)
        nameL.translatesAutoresizingMaskIntoConstraints = false
        let sub = NSTextField(labelWithString: "")
        sub.font = .systemFont(ofSize: 12)
        sub.textColor = .secondaryLabelColor
        sub.translatesAutoresizingMaskIntoConstraints = false
        subLbl = sub
        let steps = NSView()
        steps.translatesAutoresizingMaskIntoConstraints = false
        dots = []
        for (i, s) in DesktopTab.stages.enumerated() {
            let d = NSTextField(labelWithString: "○\n" + s)
            d.alignment = .center
            d.font = .systemFont(ofSize: 10)
            d.setAccessibilityIdentifier("rd-stage-\(i)")
            steps.addSubview(d); dots.append(d)
        }
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 10
        card.layer?.hbBg = "card"
        card.translatesAutoresizingMaskIntoConstraints = false
        let l = NSTextField(wrappingLabelWithString: "")
        l.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        l.translatesAutoresizingMaskIntoConstraints = false
        l.setAccessibilityIdentifier("rd-stage-log")
        card.addSubview(l); logLabel = l
        // 错误卡
        let err = NSView()
        err.wantsLayer = true
        err.layer?.cornerRadius = 8
        err.layer?.hbBg = "card"
        err.translatesAutoresizingMaskIntoConstraints = false
        err.isHidden = true
        let et = NSTextField(wrappingLabelWithString: "")
        et.font = .boldSystemFont(ofSize: 13)
        et.textColor = .systemRed
        et.translatesAutoresizingMaskIntoConstraints = false
        et.setAccessibilityIdentifier("rd-err-title")
        let ed = NSTextField(wrappingLabelWithString: "")
        ed.font = .systemFont(ofSize: 11)
        ed.textColor = .secondaryLabelColor
        ed.translatesAutoresizingMaskIntoConstraints = false
        ed.setAccessibilityIdentifier("rd-err-details")
        let retryB = HBtn(L("重试"), style: .primary)
        retryB.target = self; retryB.action = #selector(retry)
        retryB.translatesAutoresizingMaskIntoConstraints = false
        retryB.setAccessibilityIdentifier("rd-retry")
        let editB = HBtn(L("编辑主机"))
        editB.target = self; editB.action = #selector(editHost)
        editB.translatesAutoresizingMaskIntoConstraints = false
        editB.setAccessibilityIdentifier("rd-edit-host")
        let closeB = HBtn(L("关闭"))
        closeB.target = self; closeB.action = #selector(closeSelf)
        closeB.translatesAutoresizingMaskIntoConstraints = false
        closeB.setAccessibilityIdentifier("rd-close")
        let settingsB = HBtn(L("远程桌面显示与转发"))
        settingsB.target = self; settingsB.action = #selector(showRemoteSettings)
        settingsB.translatesAutoresizingMaskIntoConstraints = false
        settingsB.setAccessibilityIdentifier("rd-error-settings")
        settingsB.heightAnchor.constraint(equalToConstant:32).isActive = true
        settingsB.widthAnchor.constraint(equalToConstant:settingsB.intrinsicContentSize.width+28).isActive = true
        for button in [retryB, editB, closeB] {
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.widthAnchor.constraint(equalToConstant: max(72, button.intrinsicContentSize.width + 28)).isActive = true
        }
        [et, ed, settingsB, retryB, editB, closeB].forEach { err.addSubview($0) }
        errTitleL = et; errDetailL = ed; stageErrCard = err
        [tile, nameL, sub, steps, card, err].forEach { v.addSubview($0) }
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: v.centerXAnchor, constant: -215),
            tile.topAnchor.constraint(equalTo: v.topAnchor, constant: 40),
            nameL.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12),
            nameL.topAnchor.constraint(equalTo: tile.topAnchor, constant: 3),
            nameL.trailingAnchor.constraint(lessThanOrEqualTo: tile.leadingAnchor, constant: 430),
            sub.leadingAnchor.constraint(equalTo: nameL.leadingAnchor),
            sub.topAnchor.constraint(equalTo: nameL.bottomAnchor,
                                     constant: 2),
            steps.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            steps.topAnchor.constraint(equalTo: tile.bottomAnchor,
                                       constant: 24),
            steps.widthAnchor.constraint(equalToConstant: 430),
            steps.heightAnchor.constraint(equalToConstant: 40),
            card.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            card.topAnchor.constraint(equalTo: steps.bottomAnchor,
                                      constant: 16),
            card.widthAnchor.constraint(equalToConstant: 430),
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            card.bottomAnchor.constraint(lessThanOrEqualTo:
                v.bottomAnchor, constant: -20),
            l.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            l.leadingAnchor.constraint(equalTo: card.leadingAnchor,
                                       constant: 18),
            l.trailingAnchor.constraint(equalTo: card.trailingAnchor,
                                        constant: -18),
            l.bottomAnchor.constraint(equalTo:
                card.bottomAnchor, constant: -16),
            err.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            err.topAnchor.constraint(equalTo: card.bottomAnchor,
                                     constant: 10),
            err.widthAnchor.constraint(equalToConstant: 430),
            err.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            err.bottomAnchor.constraint(lessThanOrEqualTo:
                v.bottomAnchor, constant: -24),
            et.topAnchor.constraint(equalTo: err.topAnchor, constant: 16),
            et.leadingAnchor.constraint(equalTo: err.leadingAnchor,
                                        constant: 12),
            et.trailingAnchor.constraint(equalTo: err.trailingAnchor,
                                         constant: -12),
            ed.topAnchor.constraint(equalTo: et.bottomAnchor, constant: 4),
            ed.leadingAnchor.constraint(equalTo: err.leadingAnchor,
                                        constant: 12),
            ed.trailingAnchor.constraint(equalTo: err.trailingAnchor,
                                         constant: -12),
            ed.bottomAnchor.constraint(equalTo: settingsB.topAnchor, constant: -16),
            settingsB.leadingAnchor.constraint(equalTo:ed.leadingAnchor),
            settingsB.bottomAnchor.constraint(equalTo:retryB.topAnchor,constant:-8),
            retryB.leadingAnchor.constraint(equalTo: ed.leadingAnchor),
            retryB.bottomAnchor.constraint(equalTo: err.bottomAnchor,
                                           constant: -16),
            editB.leadingAnchor.constraint(equalTo:
                retryB.trailingAnchor, constant: 8),
            editB.bottomAnchor.constraint(equalTo: err.bottomAnchor,
                                          constant: -16),
            editB.trailingAnchor.constraint(lessThanOrEqualTo: closeB.leadingAnchor, constant: -8),
            closeB.trailingAnchor.constraint(equalTo: err.trailingAnchor,
                                             constant: -12),
            closeB.bottomAnchor.constraint(equalTo: err.bottomAnchor,
                                           constant: -16),
        ])
        // The document owns its natural height; tying it to the clip height
        // lets AppKit propagate document fitting back into the parent window.
        let documentBottom = v.bottomAnchor.constraint(equalTo: err.bottomAnchor, constant: 24)
        documentBottom.isActive = true
        for (i, d) in dots.enumerated() {
            d.translatesAutoresizingMaskIntoConstraints = false
            d.centerXAnchor.constraint(equalTo: steps.leadingAnchor,
                constant: CGFloat(430) / CGFloat(dots.count)
                    * (CGFloat(i) + 0.5)).isActive = true
            d.centerYAnchor.constraint(equalTo: steps.centerYAnchor)
                .isActive = true
        }
        stageView = stageScroll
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
        buildStageView()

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
        bannerLbl.lineBreakMode = .byTruncatingMiddle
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
        let moreB = NSPopUpButton()
        moreB.pullsDown = true
        moreB.addItem(withTitle: "")
        moreB.item(at: 0)?.image = hbIcon("dots", size: 13,
                                          tint: .labelColor)
        moreB.item(at: 0)?.isHidden = true
        moreB.bezelStyle = .inline
        moreB.appearance = NSAppearance(named: .darkAqua)
        moreB.translatesAutoresizingMaskIntoConstraints = false
        moreB.setAccessibilityIdentifier("rd-more")
        let menu = NSMenu()
        let cadI = menu.addItem(withTitle: L("发送 Ctrl+Alt+Del"),
                action: #selector(menuCad), keyEquivalent: "")
        cadI.target = self
        let winI = menu.addItem(withTitle: L("发送 Win"),
                action: #selector(menuWin), keyEquivalent: "")
        winI.target = self
        let roI = menu.addItem(withTitle: L("只读观看"),
                action: #selector(roToggle(_:)), keyEquivalent: "")
        roI.target = self
        let fitI = menu.addItem(withTitle: L("适应窗口（取消=原始大小）"),
                action: #selector(fitToggle(_:)), keyEquivalent: "")
        fitI.target = self
        fitI.state = .on
        let passI = menu.addItem(withTitle: L("快捷键透传"),
                action: #selector(passToggle(_:)), keyEquivalent: "")
        passI.target = self
        moreB.menu = menu
        let discB = TBtn(L("断开"), sm: true, remoteToolbar: true,
                        target: self, action: #selector(discClose))
        discB.setAccessibilityIdentifier("rd-disconnect")
        qPop.isHidden = true
        let controls = [resolutionButton,depthButton,audioButton,clipboardButton,settingsButton,fullscreenButton]
        for button in controls { button.applyTheme(TermTheme.for("harbor")) }
        for button in [resolutionButton,depthButton,clipboardButton,settingsButton] { button.target = self; button.action = #selector(showRemoteSettings) }
        audioButton.target = self; audioButton.action = #selector(toggleRemoteAudio)
        fullscreenButton.target = self; fullscreenButton.action = #selector(toggleRemoteFullscreen)
        for (button,id) in zip(controls,["rd-open-resolution","rd-open-color","rd-toggle-audio","rd-open-clipboard","rd-settings","rd-fullscreen"]) { button.setAccessibilityIdentifier(id) }
        let actions = NSStackView(views: controls+[moreB,discB]); actions.spacing = 7; actions.alignment = .centerY
        barActions = actions
        actions.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(actions)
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
        let labels = NSStackView(views: [lockI, fullscreenHost, fullscreenSeparator, bannerLbl, passHint, roPill, secLbl])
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
        canvas.onModifiersChanged = { [weak self] flags in self?.refreshCapabilities(flags) }
        canvas.onEscape = { [weak self] in
            guard let window = self?.popoutWindow, window.attachedSheet == nil else { return false }
            window.returnToTab(); return true
        }
        canvas.onInput = { [weak self] i in self?.onCanvasInput(i) }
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
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.widthAnchor.constraint(equalToConstant: max(72, button.intrinsicContentSize.width + 28)).isActive = true
        }
        let discActions = NSStackView(views: [reB, clB])
        discActions.spacing = 8; discActions.translatesAutoresizingMaskIntoConstraints = false
        [discLbl, discActions].forEach { discOv.addSubview($0) }
        wrap.addSubview(discOv)
        remoteStatusBadge.isHidden = true; wrap.addSubview(remoteStatusBadge)
        barInsets = [bar.leadingAnchor.constraint(equalTo:dv.leadingAnchor),bar.trailingAnchor.constraint(equalTo:dv.trailingAnchor),bar.topAnchor.constraint(equalTo:dv.topAnchor)]
        normalWrapTop = wrap.topAnchor.constraint(equalTo:bar.bottomAnchor)
        fullscreenWrapTop = wrap.topAnchor.constraint(equalTo:dv.topAnchor)
        scrollInsets = [scroll.leadingAnchor.constraint(equalTo:wrap.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:wrap.trailingAnchor),scroll.topAnchor.constraint(equalTo:wrap.topAnchor),scroll.bottomAnchor.constraint(equalTo:wrap.bottomAnchor)]
        NSLayoutConstraint.activate(barInsets + scrollInsets + [normalWrapTop])
        barHeight = bar.heightAnchor.constraint(equalToConstant:40)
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
            moreB.widthAnchor.constraint(equalToConstant:30),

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
        if origSize {
            canvas.frame = NSRect(x: 0, y: 0,
                width: max(clip.width, CGFloat(canvas?.fbW ?? 0)),
                height: max(clip.height, CGFloat(canvas?.fbH ?? 0)))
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
        remoteStatusBadge.isHidden = !connected || canvas.fbW < 1 || canvas.fbH < 1
        let size = String(format:L("%d×%d · 请求 %d-bit"),canvas.fbW,canvas.fbH,remoteSettings.colorDepth)
        let audio = proto == "vnc" ? L("不支持音频") : remoteSettings.audio ? L("声音开") : L("静音")
        remoteStatusBadge.fit(in:canvasWrap.bounds,text:size+" · "+audio+" · "+L("剪贴板")+" "+remoteSettings.clipboard.short)
    }
    private func layoutFloatingToolbar() {
        guard let floatingToolbar else { return }
        floatingToolbar.fit(in:desktopView.bounds,preferredWidth:barLabels.fittingSize.width+barActions.fittingSize.width+28,preferredHeight:barHeight.constant)
    }
    /// 布局定稿后开始一轮连接（对齐 SSHTab.startSession 时机）。
    override func startSession() { startAttempt(false) }

    // ---------- dev 钩子（DEBUG only；dev.sock `rd*` 命令） ----------
    #if DEBUG
    private var devFpsT: [Double] = []
    /// `rd`：页面状态 JSON。
    var devState: String {
        let o: [String: Any] = [
            "proto": proto, "connected": connected,
            "resolution": remoteSettings.resolution, "colorDepth": remoteSettings.colorDepth,
            "audioBytes": rd?.rd.map { hb_rd_audio_bytes($0) } ?? 0,
            "audio": remoteSettings.audio, "clipboard": remoteSettings.clipboard.rawValue,
            "popout": popoutWindow != nil, "session": rd?.rd.map { String(describing:$0) } ?? "",
            "requestedWidth": requestedSize?.0 ?? 0, "requestedHeight": requestedSize?.1 ?? 0,
            "boundPort": boundPort, "useTunnel": useTunnel,
            "via": viaName, "quality": quality, "activeQuality": activeQuality ?? -1,
            "qualityHint": qualityHint, "capabilities": secLbl?.stringValue ?? "",
            "viewOnly": viewOnly, "passthrough": passthrough,
            "fbW": canvas?.fbW ?? 0, "fbH": canvas?.fbH ?? 0,
            "countdown": countdown,
            "desktop": !(desktopView?.isHidden ?? true),
            "errorShown": !(stageErrCard?.isHidden ?? true),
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
    /// `rd-fps [sec]`：近 sec 秒内 FRAME 事件数 → fps。
    func devFps(_ sec: Double = 0) -> String {
        let now = Date().timeIntervalSince1970
        let win = sec > 0 ? sec : 10
        let n = devFpsT.filter { now - $0 <= win }.count
        return String(format: "%.1f fps (%d frames / %.0fs)",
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
        dlogFinish(connected ? "ok" : "cancelled", nil)
        dead = true
        resizeWork?.cancel(); resizeWork = nil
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
        if let popoutWindow { return popoutWindow.isKeyWindow && popoutWindow.attachedSheet == nil }
        guard let window = view.window as? MainWindow, window.isKeyWindow,
              window.tabs.indices.contains(window.selTab), window.tabs[window.selTab] === self else { return false }
        return window.attachedSheet == nil
    }
    private func refreshRemoteControls() {
        resolutionButton.setContent(remoteSettings.resolution == "auto" ? L("窗口最大") : remoteSettings.resolution == "custom" ? "\(remoteSettings.customWidth)×\(remoteSettings.customHeight)" : remoteSettings.resolution.replacingOccurrences(of:"x",with:"×"),icon:"monitor")
        depthButton.setContent("\(remoteSettings.colorDepth)-bit")
        audioButton.setContent(proto == "vnc" ? L("不支持音频") : remoteSettings.audio ? L("声音") : L("静音"),icon:remoteSettings.audio && proto == "rdp" ? "volume" : "volumeOff")
        audioButton.isEnabled = proto == "rdp"; audioButton.mode = remoteSettings.audio && proto == "rdp" ? .on : .plain
        audioButton.toolTip = proto == "vnc" ? L("VNC 不支持音频转发") : L("声音转发")
        clipboardButton.setContent(remoteSettings.clipboard.short,icon:"clipboard"); clipboardButton.mode = remoteSettings.clipboard == .none ? .plain : .share
        clipboardButton.toolTip = remoteSettings.clipboard.label
        let floating = popoutWindow != nil
        for button in barActions.arrangedSubviews.compactMap({ $0 as? TBtn }) { button.usesFloatingMetrics = floating }
        fullscreenButton.setContent(floating ? L("退出全屏")+" (Esc)" : L("全屏"),icon:floating ? "shrink" : "focus")
        fullscreenButton.mode = floating ? .fullscreenExit : .plain
        barHeight.constant = floating ? ceil(max(barLabels.fittingSize.height,barActions.fittingSize.height))+12 : 40
        settingsButton.toolTip = L("远程桌面显示与转发")
        layoutFloatingToolbar()
        if canvas != nil { updateFrameSurface() }
    }
    @discardableResult
    func applyRemoteSettings(_ settings:RemoteDesktopSettings) -> Bool {
        guard !dead, settings.isValid else { return false }
        let reconnect = remoteSettings.colorDepth != settings.colorDepth && (connected || everConnected || stageErrCard?.isHidden == false)
        let upload = !remoteSettings.clipboard.sends && settings.clipboard.sends
        remoteSettings = settings; settingsLoaded = true
        rd?.setClipboard(settings.clipboard); rd?.setAudio(settings.audio && proto == "rdp")
        refreshRemoteControls()
        if reconnect {
            stage(5,L("正在重新连接以应用色深设置")," ")
            reconnectNow()
        } else { scheduleRemoteResize() }
        if upload { lastRemoteClip = ""; maybeSendClipboard() }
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
    private func scheduleRemoteResize() {
        guard connected, !dead, let scroll else { return }
        let size = remoteSettings.dimensions(width:Int(scroll.contentSize.width),height:Int(scroll.contentSize.height))
        guard requestedSize?.0 != size.0 || requestedSize?.1 != size.1 else { return }
        resizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.dead, self.connected else { return }
            self.requestedSize = size; self.rd?.requestSize(size.0,size.1)
        }
        resizeWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:work)
    }
    @objc private func toggleRemoteAudio() {
        guard proto == "rdp" else { return }
        var settings = remoteSettings; settings.audio.toggle(); _ = applyRemoteSettings(settings)
    }
    @objc private func showRemoteSettings() {
        guard !dead, settingsModal == nil else { return }
        let modal = HModal(title:String(format:L("远程桌面显示与转发 · %@"),hname),icon:"sliders")
        let editor = RemoteSettingsEditor(session:true); editor.fill(remoteSettings,vnc:proto == "vnc")
        modal.addBody(editor)
        let height = editor.heightAnchor.constraint(equalToConstant:editor.requiredHeight); height.isActive = true
        modal.addBody(vHintBox(L("设置应用于当前会话；色深调整会重新连接。分辨率需服务器支持，未支持时保留原画面并缩放适应。保存为主机默认后沿用正常 E2EE 同步。")))
        let save = modal.addFootBtn(L("保存为主机默认"),id:"rd-save-defaults",onClick: { [weak self,weak modal] in
            guard let self else { return }
            if self.saveRemoteDefaults() { modal?.dismiss(true) }
            else if let modal { OperationFeedback.info(L("无法保存远程桌面设置，请重试"),in:modal,kind:.err) }
        })
        let done = modal.addFootBtn(L("完成"),style:.primary,accept:true,id:"rd-settings-done")
        editor.onChange = { [weak self,weak save,weak done] value in
            save?.isEnabled = value != nil; done?.isEnabled = value != nil
            if let value { _ = self?.applyRemoteSettings(value) }
        }
        editor.onResize = { [weak editor,weak modal] in height.constant = editor?.requiredHeight ?? 146; modal?.refitToContent() }
        settingsModal = modal
        modal.present(kind:"rd-settings",in:popoutWindow ?? view.window) { [weak self] _ in
            self?.settingsModal = nil
            if let self { self.canvas.window?.makeFirstResponder(self.canvas) }
        }
    }
    @objc private func toggleRemoteFullscreen() {
        if let popoutWindow { popoutWindow.returnToTab() }
        else if connected { moveToPopout() }
    }
    func moveToPopout(present:Bool = true) {
        guard !dead, popoutWindow == nil, connected || !present, settingsModal == nil else { return }
        let window = RemoteDesktopWindow(screen:view.window?.screen ?? NSScreen.main,title:hname)
        popoutOwner = view.window as? MainWindow
        let placeholder = NSView(); placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.wantsLayer = true; placeholder.layer?.hbBg = "rdBg"; view.addSubview(placeholder)
        NSLayoutConstraint.activate([placeholder.leadingAnchor.constraint(equalTo:view.leadingAnchor),placeholder.trailingAnchor.constraint(equalTo:view.trailingAnchor),placeholder.topAnchor.constraint(equalTo:view.topAnchor),placeholder.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        let label = NSTextField(labelWithString:L("当前会话已跳出全屏显示")); label.textColor = .white; label.font = .systemFont(ofSize:17,weight:.semibold)
        let back = HBtn(L("返回窗口内显示"),style:.primary); back.setAccessibilityIdentifier("rd-return-to-tab")
        back.onTap = { [weak window] in window?.returnToTab() }
        let stack = NSStackView(views:[label,back]); stack.orientation = .vertical; stack.spacing = 16; stack.translatesAutoresizingMaskIntoConstraints = false; placeholder.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo:placeholder.centerXAnchor),stack.centerYAnchor.constraint(equalTo:placeholder.centerYAnchor)])
        remotePlaceholder = placeholder
        NSLayoutConstraint.deactivate(desktopConstraints); desktopView.removeFromSuperview()
        desktopView.translatesAutoresizingMaskIntoConstraints = true; desktopView.autoresizingMask = [.width,.height]
        normalWrapTop.isActive = false; fullscreenWrapTop.isActive = true
        NSLayoutConstraint.deactivate(barInsets); remoteBar.removeFromSuperview()
        bannerLbl.isHidden = true;secLbl.isHidden = true;routeLock?.isHidden = true
        fullscreenHost.isHidden = false;fullscreenSeparator.isHidden = false
        barLabels.spacing = 8;barActions.spacing = 8;labelInset.constant = 10;actionInset.constant = -10
        barLine.isHidden = true; remoteBar.layer?.hbBgResolver = { NSColor.clear.cgColor }
        let floating = RdFloatingToolbar(content:remoteBar); floatingToolbar = floating
        desktopView.addSubview(floating,positioned:.above,relativeTo:canvasWrap)
        window.contentView = desktopView; popoutWindow = window
        window.onReturn = { [weak self] in self?.restoreFromPopout() }
        window.onEnterFullscreen = { [weak self] in
            guard let self,self.popoutWindow != nil else { return }
            ViewEntrance.show(self.desktopView,duration:0.24,scale:0.985,key:"harbor-remote-fullscreen")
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
        let owner = popoutOwner ?? view.window as? MainWindow
        popoutOwner = nil
        ViewEntrance.cancel(in:desktopView)
        window.onReturn = nil; window.onEnterFullscreen = nil; window.delegate = nil; window.contentView = NSView()
        desktopView.removeFromSuperview(); desktopView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(desktopView); NSLayoutConstraint.activate(desktopConstraints)
        remotePlaceholder?.removeFromSuperview(); remotePlaceholder = nil
        fullscreenWrapTop.isActive = false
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
        if activate {
            owner?.selectTab(self)
            view.window?.makeKeyAndOrderFront(nil); view.window?.makeFirstResponder(canvas)
        }
    }
}
