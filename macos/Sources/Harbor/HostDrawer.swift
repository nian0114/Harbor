import AppKit
import CHarbor
import HarborKit

/// Read actual connection metadata; prototype credentials/fingerprints are examples.
enum HostDetailPresentation {
    static func authentication(_ host: HostRec,keyName: String?=nil,confirm: Bool=false,biometric: Bool=false) -> String {
        if host.auth == "ask",host.proto != "local" { return L("每次连接时输入（不保存）") }
        switch host.proto {
        case "local":return L("本机用户")
        case "rdp":return L("NLA / 密码（由服务端协商）")
        case "vnc":return L("VNC 认证（由服务端协商）")
        default:
            switch host.auth {
            case "password":return L("保存密码（加密同步）")
            case "agent":return "SSH Agent"
            case "none":return L("无认证")
            case "key", "cert":
                let name=keyName ?? (host.identityFile.isEmpty ? L("未选择密钥") : host.identityFile)
                let method=confirm ? (biometric ? " · Touch ID" : " · "+L("使用前确认")) : ""
                return (host.auth == "cert" ? L("SSH 证书认证") : L("密钥"))+" · "+name+method
            default:return L("自动（Agent / 默认密钥 / 密码）")
            }
        }
    }
    static func route(_ host: HostRec,hosts: [HostRec]) -> String {
        let ids=host.tunnel=="ssh" ? (host.via.isEmpty ? [] : [host.via]) : host.jumps
        if ids.isEmpty { return host.tunnel=="ssh" ? L("未选择 SSH 隧道主机") : L("直连") }
        func endpoint(_ value: HostRec) -> String {
            let address=value.address.isEmpty ? value.label : value.address
            let bracketed=address.contains(":") && !address.hasPrefix("[") ? "["+address+"]" : address
            return (value.user.isEmpty ? "" : value.user+"@")+bracketed+":"+String(value.port)
        }
        return (ids.map { id in hosts.first(where: {$0.id==id}).map(endpoint) ?? L("已删除的跳板") }+[endpoint(host)]).joined(separator: " → ")
    }
    static func fingerprints(_ host: HostRec,in vault: OpaquePointer?) -> [String] {
        guard let vault else { return [] }
        var objects: UnsafeMutablePointer<OpaquePointer?>?;var count=0
        guard hb_vault_list(vault,"known",&objects,&count)==HB_OK else { return [] }
        defer { hb_obj_list_free(objects,count) }
        return (0..<count).compactMap { index -> String? in
            guard let object=objects?[index],hb_obj_get_str(object,"host").str==host.address,
                  hb_obj_get_int(object,"port",22)==Int64(host.port) else { return nil }
            let fingerprint=hb_obj_get_str(object,"fingerprint").str
            return fingerprint.isEmpty ? nil : KeyStorage.kind(of: object)+" "+fingerprint
        }.sorted()
    }
    static func syncText(_ service: SyncService) -> String {
        if service.state == .signedOut { return L("仅保存在本机") }
        if !service.scopeGet("hosts") { return L("主机同步已关闭") }
        return "E2EE · "+service.statusText
    }
}

/// A row uses its value's actual wrapped height; its key never wraps.
final class HostDrawerRow: NSView {
    let keyLabel=NSTextField(labelWithString: "")
    let valueLabel=NSTextField(wrappingLabelWithString: "")
    private let separator=NSView()
    var last=false { didSet { separator.isHidden=last } }
    override var isFlipped: Bool { true }
    init(key: String,value: String,id: String) {
        super.init(frame: .zero)
        setAccessibilityIdentifier("drawer-row-"+id)
        let font = NSFont.systemFont(ofSize: 12.5)
        let valueFont = vCodeFont(size: 12.5)
        let fallback = NSFont(name: "PingFangSC-Regular", size: 12.5) ?? font
        keyLabel.font = font; keyLabel.hbText="text3"
        keyLabel.attributedStringValue = vSystemText(key, font: font, fallbackFont: fallback, breakMode: .byClipping)
        valueLabel.font = valueFont; valueLabel.hbText="text"
        let text = NSMutableAttributedString(attributedString: vSystemText(value, font: valueFont,
            fallbackFont: fallback, breakMode: .byCharWrapping))
        let attributes = text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : [:]
        let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        paragraph.alignment = .right; paragraph.lineBreakMode = .byCharWrapping
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        valueLabel.attributedStringValue = text
        valueLabel.alignment = .right;valueLabel.lineBreakMode = .byCharWrapping
        valueLabel.maximumNumberOfLines=0;valueLabel.isSelectable=true;valueLabel.toolTip=value
        valueLabel.setAccessibilityIdentifier("drawer-value-"+id)
        separator.wantsLayer=true;separator.layer?.hbBg="drawerRowLine"
        [keyLabel,valueLabel,separator].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { nil }
    func height(for width: CGFloat) -> CGFloat {
        let key=ceil(keyLabel.intrinsicContentSize.width)
        let available=max(1,width-key-12)
        let value=valueLabel.attributedStringValue.boundingRect(with: NSSize(width: available,height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin,.usesFontLeading])
        return max(ceil(keyLabel.intrinsicContentSize.height),ceil(value.height))+18+(last ? 0 : 1)
    }
    override func layout() {
        super.layout()
        let width=ceil(keyLabel.intrinsicContentSize.width)
        keyLabel.frame=keyLabel.frame(forAlignmentRect: NSRect(x: 0,y: 9,width: width,height: ceil(keyLabel.intrinsicContentSize.height)))
        let value=NSRect(x: width+12,y: 9,width: max(0,bounds.width-width-12),height: max(0,bounds.height-18-(last ? 0 : 1)))
        valueLabel.preferredMaxLayoutWidth=value.width
        valueLabel.frame=valueLabel.frame(forAlignmentRect: value)
        separator.frame=NSRect(x: 0,y: bounds.height-1,width: bounds.width,height: 1)
    }
}

final class HostDrawer: NSView {
    var onClose: (() -> Void)?
    var onConnect: ((HostRec) -> Void)?
    var onEdit: ((HostRec) -> Void)?
    var onDup: ((HostRec) -> Void)?
    var onSftp: ((HostRec) -> Void)?
    var onDel: ((HostRec) -> Void)?
    private let host: HostRec
    private let bodyScroll=NSScrollView(),body=FlippedView(),foot=FlippedView()
    private let syncTag=hbTagLabel("")
    private var tags: [NSTextField]=[]
    private var rows: [HostDrawerRow]=[]
    private var hint: NSView?
    private var sftp: HBtn?
    private var footButtons: [HBtn]=[]
    private var observers: [NSObjectProtocol]=[]
    private let footerLine=NSView()
    private let titleLabel=NSTextField(labelWithString: "")
    private let close=ModalCloseButton(target: nil,action: nil)
    override var isFlipped: Bool { true }
    init(host: HostRec,store: HostStore,frame: NSRect) {
        self.host=host
        super.init(frame: frame)
        hbForegroundScope="text"
        setAccessibilityIdentifier("host-drawer");wantsLayer=true;layer?.hbBg="card"
        layer?.cornerRadius=12;layer?.maskedCorners=[.layerMinXMinYCorner]
        layer?.borderWidth=ModalLayout.borderWidth;layer?.hbBorder="overlayBorder"
        vApplyPopupShadow(self,radius:12)
        let edge=ModalLayout.borderWidth
        let tile=NSView(frame: NSRect(x: edge+22,y: edge+18,width: 32,height: 32));tile.wantsLayer=true;tile.layer?.cornerRadius=9
        let os=osTile(host.os);tile.layer?.backgroundColor=os.bg.color.cgColor
        let image=NSImageView(image: hbIcon(os.icon,size: 20,tint: .white));image.frame=NSRect(x: 6,y: 6,width: 20,height: 20)
        tile.addSubview(image);addSubview(tile)
        titleLabel.stringValue=host.label;titleLabel.font = .boldSystemFont(ofSize: 16);titleLabel.hbText="text"
        titleLabel.lineBreakMode = .byTruncatingTail;titleLabel.toolTip=host.label;titleLabel.setAccessibilityIdentifier("drawer-title")
        addSubview(titleLabel)
        close.target=self;close.action=#selector(hitClose);close.setAccessibilityIdentifier("drawer-close");addSubview(close)
        let headLine=NSView(frame: NSRect(x: edge,y: edge+56,width: max(0,frame.width-2*edge),height: 1))
        headLine.wantsLayer=true;headLine.layer?.hbBg="line";headLine.autoresizingMask=[.width];addSubview(headLine)
        bodyScroll.hasVerticalScroller=true;bodyScroll.drawsBackground=false
        // Native shadow/appearance composition must not introduce a legacy
        // scrollbar gutter and shrink the drawer's established text column.
        bodyScroll.scrollerStyle = .overlay
        bodyScroll.setAccessibilityIdentifier("drawer-body-scroll");bodyScroll.documentView=body;addSubview(bodyScroll)
        func addTag(_ text: String,green: Bool=false) { let tag=hbTagLabel(text,green: green);tags.append(tag);body.addSubview(tag) }
        if !host.via.isEmpty || host.tunnel=="ssh" { addTag(L("SSH 隧道"),green: true) }
        if !host.group.isEmpty { addTag(host.group) }
        if host.proto=="local" { addTag(L("本地")) }
        syncTag.stringValue=HostDetailPresentation.syncText(SyncService.shared);syncTag.frame.size=syncTag.intrinsicContentSize
        syncTag.setAccessibilityIdentifier("drawer-sync-status");tags.append(syncTag);body.addSubview(syncTag)
        var keyName: String?;var confirms=false
        if !host.keyId.isEmpty,let key=Vault.shared.get(host.keyId) {
            keyName=hb_obj_get_str(key,"name").str;confirms=hb_obj_get_bool(key,"confirm",false);hb_obj_free(key)
        }
        let rawAddress = host.address.isEmpty ? host.label : host.address
        let address = rawAddress.contains(":") && !rawAddress.hasPrefix("[") ? "["+rawAddress+"]" : rawAddress
        let endpoint = host.port > 0 ? address+":"+String(host.port) : address
        var values: [(String,String,String)]=[
            (L("地址"),endpoint,"address"),
            (L("用户名"),host.user.isEmpty && host.proto != "local" ? L("连接时输入（未保存）") : host.user,"user"),
            (L("认证"),HostDetailPresentation.authentication(host,keyName: keyName,confirm: confirms,biometric: Biometric.canEvaluate()),"authentication"),
            (L("协议"),host.proto.uppercased(),"protocol"),
            (L("操作系统"),HostPresentation.systemName(host).isEmpty ? L("连接后自动探测") : HostPresentation.systemName(host),"system"),
            (L("分组"),host.group.isEmpty ? L("未分组") : host.group,"group"),
            (L("跳板 / 隧道"),HostDetailPresentation.route(host,hosts: store.hosts),"route"),
            (L("最近连接"),recentConnectionText(),"recent")]
        if host.proto == "ssh" || host.proto.isEmpty {
            values.insert((L("SSH 会话模式"),host.sessionMode == "persistent" ? L("Harbor 持久会话（over SSH · 开源组件）") : L("标准 SSH（零部署）"),"session-mode"),at:4)
        }
        for (key,value,id) in values { let row=HostDrawerRow(key: key,value: value,id: id);body.addSubview(row);rows.append(row) }
        rows.last?.last=true
        rows.last?.valueLabel.setAccessibilityIdentifier("drawer-recent-connection")
        if host.proto=="ssh" || host.proto.isEmpty {
            let fingerprints=HostDetailPresentation.fingerprints(host,in: Vault.shared.vault)
            let text=fingerprints.isEmpty ? L("尚未验证主机指纹；首次连接时请核对，已保存指纹详见已知主机。") : L("已保存的主机指纹：")+"\n"+fingerprints.joined(separator: "\n")+"\n"+L("指纹来源：本机已知主机。")
            let hint=vHintBox(text);hint.setAccessibilityIdentifier("drawer-fingerprint-hint");body.addSubview(hint);self.hint=hint
            let sftp=HBtn("SFTP",sm: true,icon: "folder");sftp.usesMeasuredContent=true;sftp.target=self;sftp.action=#selector(hitSftp);sftp.setAccessibilityIdentifier("drawer-sftp")
            body.addSubview(sftp);self.sftp=sftp
        }
        foot.setAccessibilityIdentifier("drawer-footer");addSubview(foot)
        footerLine.wantsLayer=true;footerLine.layer?.hbBg="line";foot.addSubview(footerLine)
        for (title,style,icon,id,action) in [
            (L("连接"),HBtn.Style.primary,"plug","drawer-connect",#selector(hitConnect)),
            (L("编辑"),.gray,"","drawer-edit",#selector(hitEdit)),
            (L("复制"),.gray,"","drawer-dup",#selector(hitDup)),
            ("",.danger,"trash","drawer-del",#selector(hitDel))] {
            let button=HBtn(title,style: style,icon: icon.isEmpty ? nil : icon)
            button.usesMeasuredContent=true;button.iconSizeOverride=13;button.target=self;button.action=action;button.setAccessibilityIdentifier(id)
            if id=="drawer-del" { button.toolTip=L("删除主机");button.setAccessibilityLabel(L("删除主机")) }
            foot.addSubview(button);footButtons.append(button)
        }
        observers.append(NotificationCenter.default.addObserver(forName: .hbVaultChanged,object: nil,queue: .main) { [weak self] notification in
            guard let self,notification.userInfo?["type"] as? String=="log",let row=self.rows.last else { return }
            row.valueLabel.stringValue=self.recentConnectionText();row.valueLabel.toolTip=row.valueLabel.stringValue;self.needsLayout=true
        })
        observers.append(NotificationCenter.default.addObserver(forName: .hbSyncChanged,object: nil,queue: .main) { [weak self] _ in
            guard let self else { return };self.syncTag.stringValue=HostDetailPresentation.syncText(SyncService.shared)
            self.syncTag.frame.size=self.syncTag.intrinsicContentSize;self.needsLayout=true
        })
        needsLayout=true
    }
    required init?(coder: NSCoder) { nil }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    func startEntrance(reduceMotion: Bool = ViewEntrance.reduceMotion) {
        stopEntrance()
        guard !reduceMotion, let layer, window != nil else { return }
        let movement = CABasicAnimation(keyPath: "transform.translation.x")
        movement.fromValue = 40; movement.toValue = 0; movement.duration = 0.22
        movement.timingFunction = CAMediaTimingFunction(name: .linear)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.5; opacity.toValue = 1; opacity.duration = 0.22
        opacity.timingFunction = CAMediaTimingFunction(name: .linear)
        let entrance = CAAnimationGroup()
        entrance.animations = [movement, opacity]; entrance.duration = 0.22
        entrance.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        // Start at commit, after AppKit has laid out/drawn the new drawer. An
        // explicit wall-clock beginTime spends the 220ms budget on first layout.
        ViewEntrance.add(entrance,to:layer,key:"drawer-entrance")
    }
    func stopEntrance() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: "drawer-entrance")
        layer?.opacity = 1; layer?.transform = CATransform3DIdentity
        CATransaction.commit()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        vUpdatePopupShadow(self,radius:12,outline:shadowOutline)
        if window == nil { stopEntrance() }
    }
    override func viewDidHide() { super.viewDidHide(); stopEntrance() }
    private func recentConnectionText() -> String {
        guard let vault=Vault.shared.vault,let recent=ConnectionLog.latest(for: host.id,in: vault) else { return L("尚无本地连接记录") }
        return LogFormat.date(recent.timestamp)+" · "+LogFormat.result(recent.result,durationS: recent.duration).0
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size);needsLayout=true }
    /// CSS .modal.drawer rounds only the upper-left corner. The shadow's
    /// silhouette must not round the three square corners of this sheet.
    private var shadowOutline: CGPath {
        let b=bounds,r=max(0,min(12,b.width,b.height)),k:CGFloat=0.5522847498307936
        let path=CGMutablePath()
        path.move(to:CGPoint(x:b.minX+r,y:b.minY))
        path.addLine(to:CGPoint(x:b.maxX,y:b.minY))
        path.addLine(to:CGPoint(x:b.maxX,y:b.maxY))
        path.addLine(to:CGPoint(x:b.minX,y:b.maxY))
        path.addLine(to:CGPoint(x:b.minX,y:b.minY+r))
        path.addCurve(to:CGPoint(x:b.minX+r,y:b.minY),
                      control1:CGPoint(x:b.minX,y:b.minY+r*(1-k)),
                      control2:CGPoint(x:b.minX+r*(1-k),y:b.minY))
        path.closeSubpath()
        return path
    }
    override func layout() {
        super.layout()
        let w=bounds.width,edge=ModalLayout.borderWidth,innerWidth=max(0,w-2*edge)
        close.frame.origin=NSPoint(x: w-edge-22-ModalLayout.closeSize.width,y: edge+18+(32-ModalLayout.closeSize.height)/2)
        titleLabel.frame=NSRect(x: edge+64,y: edge+24,width: max(0,close.frame.minX-12-edge-64),height: 20)
        let footerHeight=(footButtons.map { $0.paddedContentSize.height }.max() ?? 34)+35
        foot.frame=NSRect(x: edge,y: bounds.height-edge-footerHeight,width: innerWidth,height: footerHeight)
        footerLine.frame=NSRect(x: 0,y: 0,width: innerWidth,height: 1)
        var x: CGFloat=22
        for (index,button) in footButtons.enumerated() {
            let size=button.paddedContentSize
            button.frame=NSRect(x: index==3 ? innerWidth-22-size.width : x,y: 15+(footerHeight-35-size.height)/2,width: size.width,height: size.height)
            x+=size.width+9
        }
        bodyScroll.frame=NSRect(x: edge,y: edge+57,width: innerWidth,height: max(0,foot.frame.minY-edge-57));bodyScroll.tile()
        let width=bodyScroll.contentView.bounds.width,inner=max(0,width-44)
        var tx: CGFloat=22,y: CGFloat=12,tagHeight: CGFloat=0
        var tagRow:[NSTextField]=[]
        func finishTagRow() {
            for tag in tagRow { tag.frame.size.height=tagHeight }
            tagRow.removeAll()
        }
        for tag in tags {
            var size=tag.intrinsicContentSize;size.width=min(size.width,inner)
            if tx>22,tx+size.width>width-22 { finishTagRow();tx=22;y+=tagHeight+6;tagHeight=0 }
            tag.frame=NSRect(origin: NSPoint(x: tx,y: y),size: size);tx+=size.width+6;tagHeight=max(tagHeight,size.height)
            tagRow.append(tag)
        }
        finishTagRow()
        y+=tagHeight+12
        for row in rows {
            let height=row.height(for: inner);row.frame=NSRect(x: 22,y: y,width: inner,height: height);row.needsLayout=true;y+=height
        }
        if let hint {
            y+=12;hint.frame.size.width=inner;hint.layoutSubtreeIfNeeded()
            let height=hint.fittingSize.height
            hint.frame=NSRect(x: 22,y: y,width: inner,height: height);y+=height
        }
        if let sftp { y+=12;sftp.frame=NSRect(origin: NSPoint(x: 22,y: y),size: sftp.paddedContentSize);y+=sftp.frame.height }
        body.frame=NSRect(x: 0,y: 0,width: width,height: y+20)
        vUpdatePopupShadow(self,radius:12,outline:shadowOutline)
    }
    @objc private func hitClose() { onClose?() }
    @objc private func hitConnect() { onConnect?(host) }
    @objc private func hitEdit() { onEdit?(host) }
    @objc private func hitDup() { onDup?(host) }
    @objc private func hitSftp() { onSftp?(host) }
    @objc private func hitDel() { onDel?(host) }
}
