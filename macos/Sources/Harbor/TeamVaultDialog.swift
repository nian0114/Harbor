import AppKit
import HarborKit
import CHarbor
import CryptoKit

/// Public codes pin identities through the channel the people already trust.
/// They contain no group key and never grant access without owner approval.
enum TeamIdentityCode {
    static func preview(_ code:String)->String? {
        let prefixes=["harbor-team-v1.","harbor-team-request-v1."]
        guard code.utf8.count<16384,let prefix=prefixes.first(where:code.hasPrefix) else { return nil }
        var encoded=String(code.dropFirst(prefix.count)).replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        encoded += String(repeating:"=",count:(4-encoded.count%4)%4)
        guard let data=Data(base64Encoded:encoded),let json=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let server=json["server"] as? String,let team=json["team"] as? String,
              let publicKey=(json["sign"] ?? json["owner_key"]) as? String else { return nil }
        var pk=publicKey.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        pk += String(repeating:"=",count:(4-pk.count%4)%4)
        guard let bytes=Data(base64Encoded:pk),bytes.count==32 else { return nil }
        let fingerprint=Data(SHA256.hash(data:bytes)).base64EncodedString().replacingOccurrences(of:"=",with:"")
        return server+"\n"+team+"\n"+(json["id"] as? String ?? json["owner"] as? String ?? "")+"\nSHA256:"+fingerprint
    }
}

enum TeamVaultDialog {
    static func present(in parent:NSWindow?,selected:String?=nil) {
        guard let parent,parent.attachedSheet==nil else { return }
        let modal=HModal(title:L("团队共享凭据库"),icon:"key",width:720)
        let panel=TeamVaultPanel(selected:selected);panel.refit={ [weak modal] in modal?.refitToContent() }
        modal.addBody(panel)
        modal.addFootBtn(L("关闭"),accept:false)
        modal.present(kind:"team-vault",in:parent) { _ in }
    }
}

// A long identity code must not contribute its text width to the sheet's fitting size.
final class TeamVaultField: NSTextField {
    override var intrinsicContentSize: NSSize {
        NSSize(width:NSView.noIntrinsicMetric, height:super.intrinsicContentSize.height)
    }
}

final class TeamVaultPanel:NSStackView,NSTextFieldDelegate {
    private let scroll = NSScrollView()
    private let service=TeamVaultService.shared
    private let library=NSPopUpButton(),details=VFlippedStack(),editor=VFlippedStack()
    private let status=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2")
    private let feedback=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red")
    private var observer:NSObjectProtocol?,selectedID:String?
    private var editorGeneration=UUID()
    private weak var codeField:NSTextField?,identityPreview:NSTextField?
    var refit:(()->Void)?
    private var selected:TeamVaultSummary? { service.entries.first { $0.accessID==selectedID } }
    init(selected:String?) {
        selectedID=selected
        super.init(frame:.zero);orientation = .vertical;alignment = .leading;spacing=10
        setAccessibilityIdentifier("team-vault-panel")
        library.target=self;library.action=#selector(selectLibrary);library.setAccessibilityIdentifier("team-library")
        library.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        library.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let top=NSStackView(views:[formField(library),button(L("新建"),style:.primary) { [weak self] in self?.createEditor() },
            button(L("加入")) { [weak self] in self?.joinEditor() },button(L("刷新")) { [weak self] in
                guard let self,let id=self.selectedID else { return };self.service.refresh(id)
            }])
        top.spacing=8;top.orientation = .horizontal;add(top)
        add(status);add(feedback);feedback.isHidden=true
        scroll.drawsBackground=false;scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        details.orientation = .vertical;details.alignment = .leading;details.spacing=10;details.translatesAutoresizingMaskIntoConstraints=false
        scroll.documentView=details;details.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive=true
        scroll.heightAnchor.constraint(equalToConstant:340).isActive=true;add(scroll)
        editor.orientation = .vertical;editor.alignment = .leading;editor.spacing=12;add(editor)
        editor.isHidden=true
        observer=NotificationCenter.default.addObserver(forName:TeamVaultService.changed,object:nil,queue:.main) { [weak self] _ in self?.reload() }
        reload()
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    private func add(_ view:NSView,to stack:NSStackView?=nil) {
        let stack=stack ?? self;view.translatesAutoresizingMaskIntoConstraints=false;stack.addArrangedSubview(view)
        if !(view is HBtn) { view.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true }
    }
    private func clear(_ stack:NSStackView) { stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0);$0.removeFromSuperview() } }
    private func button(_ title:String,style:HBtn.Style = .gray,_ action:@escaping ()->Void)->HBtn {
        let value=HBtn(title,style:style,sm:true)
        value.minimumContentHeight=30
        value.constrainToContent()
        value.onTap=action
        return value
    }
    private func divider() {
        let line=NSBox()
        line.boxType = .separator
        add(line,to:details)
    }
    private func section(_ title:String) {
        divider()
        add(vWrappedLabel(title,font:.systemFont(ofSize:13,weight:.semibold),token:"text"),to:details)
    }
    private func label(_ text:String)->NSTextField { vWrappedLabel(text,font:.systemFont(ofSize:12),token:"text2") }
    @objc private func selectLibrary() {
        editorGeneration=UUID()
        selectedID=library.selectedItem?.representedObject as? String;resetEditor();reload()
    }
    private func reload() {
        library.removeAllItems()
        for entry in service.entries {
            library.addItem(withTitle:entry.name);library.lastItem?.representedObject=entry.accessID
        }
        if let id=selectedID,let index=service.entries.firstIndex(where: { $0.accessID==id }) { library.selectItem(at:index) }
        else { selectedID=service.entries.first?.accessID }
        clear(details)
        scroll.isHidden = !editor.isHidden || selected == nil || !service.signedIn
        guard service.signedIn else { status.stringValue=L("请先在账号页登录 Harbor 账号");refit?();return }
        guard let entry=selected else { status.stringValue=L("创建团队库，或粘贴管理员提供的加入码");refit?();return }
        let state=entry.status == "active" ? (entry.owner ? L("管理员") : entry.role == "editor" ? L("可编辑") : L("只读"))
            : entry.status == "waiting" ? L("等待管理员加入") : entry.status == "revoked" ? L("访问已撤销")
            : entry.status == "pending" ? L("尚待确认创建") : L("需要刷新")
        status.stringValue=entry.name+" · "+state+(service.busy.contains(entry.accessID) ? " · "+L("处理中…") : "")
        if let error=service.errors[entry.accessID] { add(vWrappedLabel(error,font:.systemFont(ofSize:12),token:"red"),to:details) }
        if entry.status == "pending" { add(button(L("重试发布")) { [weak self] in self?.service.retryCreate(entry.accessID) { [weak self] in self?.result($0,clearEditor:false) } },to:details) }
        add(button(L("复制加入码")) { [weak self] in
            guard let self,let code=self.service.invite(entry.accessID) else { return }
            ClipboardCopy.publish(code,success:L("加入码已复制"),from:self)
        },to:details)
        if !entry.owner {
            add(button(L("复制本人请求码")) { [weak self] in
                guard let self,let code=self.service.requestCode(entry.accessID) else { return }
                ClipboardCopy.publish(code,success:L("请求码已复制"),from:self)
            },to:details)
        }
        if entry.status == "waiting" || entry.status == "revoked" {
            add(label(L("加入码不包含凭据或共享密钥。成员须把加入请求码交给管理员，管理员核对身份后才能授权。")),to:details)
        }
        section(L("凭据"))
        if entry.editable {
            let actions=NSStackView(views:[button(L("新建密码凭据"),style:.primary) { [weak self] in self?.passwordEditor() },
                button(L("发布本地凭据")) { [weak self] in self?.publishEditor() },
                button(L("修改库名称")) { [weak self] in self?.renameEditor() }]);actions.spacing=8;add(actions,to:details)
        }
        for item in entry.items {
            guard let id=item["id"] as? String else { continue }
            let name=item["name"] as? String ?? id,isPassword=item["type"] as? String == "cred"
            let row=NSStackView();row.orientation = .horizontal;row.spacing=8
            row.addArrangedSubview(label(name+" · "+(isPassword ? L("密码") : L("SSH 密钥"))))
            row.addArrangedSubview(NSView())
            if entry.editable {
                row.addArrangedSubview(button(L("编辑")) { [weak self] in
                    if isPassword { self?.passwordEditor(id:id,name:name) } else { self?.itemNameEditor(id:id,name:name) }
                })
                row.addArrangedSubview(button(L("删除"),style:.danger) { [weak self] in
                    self?.confirm(L("删除此团队凭据？已有主机引用将在下次连接时不可用。")) { [weak self] in
                        self?.change(entry.accessID,["op":"delete","id":id])
                    }
                })
            }
            add(row,to:details)
        }
        if entry.items.isEmpty { add(label(L("暂无共享凭据")),to:details) }
        section(L("成员"))
        if entry.owner,entry.status == "active" { add(button(L("添加或调整成员")) { [weak self] in self?.memberEditor() },to:details) }
        for member in entry.members {
            guard let id=member["id"] as? String else { continue }
            let role=member["role"] as? String ?? "viewer"
            let text=id+" · "+(role == "owner" ? L("管理员") : role == "editor" ? L("可编辑") : L("只读"))
            let row=NSStackView(views:[label(text),NSView()]);row.spacing=8
            if entry.owner,role != "owner" {
                row.addArrangedSubview(button(L("移除"),style:.danger) { [weak self] in
                    self?.confirm(L("移除此成员并轮换共享密钥？此操作阻止后续访问，无法收回对方已下载的旧凭据。")) { [weak self] in
                        self?.change(entry.accessID,["op":"revoke","account":id])
                    }
                })
            }
            add(row,to:details)
        }
        if entry.owner,entry.status == "active" {
            divider()
            add(button(L("删除团队库"),style:.danger) { [weak self] in
                self?.confirm(L("删除此团队库？所有成员将失去后续访问，已下载的旧凭据无法收回。")) { [weak self] in
                    guard let self else { return }
                    self.perform { self.service.delete(entry.accessID,completion:$0) }
                }
            },to:details)
        }
        refit?()
    }
    private func resetEditor() {
        editorGeneration=UUID()
        clear(editor)
        codeField=nil
        identityPreview=nil
        feedback.isHidden=true
        editor.isHidden=true
        scroll.isHidden = selected == nil || !service.signedIn
    }
    private func beginEditor(_ title:String) {
        resetEditor()
        scroll.isHidden=true
        editor.isHidden=false
        add(label(title),to:editor)
    }
    private func field(_ title:String,value:String="",secure:Bool=false)->NSTextField {
        let input:NSTextField=secure ? NSSecureTextField() : TeamVaultField()
        input.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        input.usesSingleLineMode=true
        input.cell?.isScrollable=true
        input.stringValue=value;input.font = .systemFont(ofSize:13)
        input.isBordered=false;input.drawsBackground=false;input.focusRingType = .none
        add(formLabeledGroup(title,input:formField(input)),to:editor);return input
    }
    private func editorActions(_ title:String=L("保存"),style:HBtn.Style = .primary,_ save:@escaping ()->Void) {
        let row=NSStackView(views:[NSView(),button(L("取消")) { [weak self] in
            self?.resetEditor();self?.refit?()
        },button(title,style:style,save)])
        row.spacing=8
        add(row,to:editor);refit?()
    }
    private func result(_ error:String?,clearEditor:Bool=true) {
        if error==nil,clearEditor { resetEditor();reload() }
        feedback.hbText = error == nil ? "greenPillFg" : "red"
        feedback.stringValue=error ?? L("已保存")
        feedback.isHidden=false
        refit?()
    }
    private func editorControls(_ view:NSView)->[NSControl] {
        (view as? NSControl).map { [$0] } ?? view.subviews.flatMap(editorControls)
    }
    private func perform(_ action:(@escaping (String?)->Void)->Void) {
        let generation=editorGeneration
        let bookmark=window.map { FocusBookmark(window:$0) }
        editorControls(editor).forEach { $0.isEnabled=false }
        action { [weak self] error in
            guard let self,self.editorGeneration==generation else { return }
            self.editorControls(self.editor).forEach { $0.isEnabled=true }
            self.result(error)
            if error != nil,let window=self.window { _=bookmark?.restore(in:window,within:self.editor) }
        }
    }
    private func change(_ id:String,_ operation:[String:Any]) {
        perform { service.change(id,operation:operation,completion:$0) }
    }
    private func createEditor() {
        beginEditor(L("新建端到端加密的团队库"));let name=field(L("名称"))
        editorActions { [weak self] in
            guard let self else { return };self.perform { self.service.create(name:name.stringValue,completion:$0) }
        }
    }
    private func joinEditor() {
        beginEditor(L("请通过可信渠道核对管理员账号及公钥指纹后加入。加入后需把请求码交给管理员。"))
        let code=field(L("加入码"));code.delegate=self;codeField=code
        let preview=label("");identityPreview=preview;add(preview,to:editor)
        editorActions(L("确认身份并加入")) { [weak self] in
            guard let self else { return }
            guard TeamIdentityCode.preview(code.stringValue) != nil else { self.result(L("请输入有效的公开身份码"));return }
            let (request,error)=self.service.join(code:code.stringValue)
            if let error { self.result(error);return }
            if let request {
                self.beginEditor(L("将此请求码通过可信渠道交给管理员；管理员授权后点击刷新。"))
                let output=self.field(L("加入请求码"),value:request);output.isEditable=false;output.isSelectable=true
                self.editorActions(L("复制请求码")) { [weak self] in
                    guard let self else { return };ClipboardCopy.publish(request,success:L("请求码已复制"),from:self)
                }
            }
        }
    }
    func controlTextDidChange(_ notification:Notification) {
        guard let codeField else { return };identityPreview?.stringValue=TeamIdentityCode.preview(codeField.stringValue) ?? L("请输入有效的公开身份码")
        refit?()
    }
    private func memberEditor() {
        guard let entry=selected else { return }
        beginEditor(L("粘贴成员本人提供的请求码，并通过可信渠道核对账号及公钥指纹。"))
        let request=field(L("成员请求码"));request.delegate=self;codeField=request
        let preview=label("");identityPreview=preview;add(preview,to:editor)
        let role=NSPopUpButton();role.addItems(withTitles:[L("只读：可连接，不能修改共享凭据"),L("可编辑：可更新凭据，不能管理成员")])
        add(formLabeledGroup(L("权限"),input:formField(role)),to:editor)
        editorActions(L("确认身份并授权")) { [weak self] in
            guard TeamIdentityCode.preview(request.stringValue) != nil else { self?.result(L("请输入有效的公开身份码"));return }
            self?.change(entry.accessID,["op":"member","request":request.stringValue,"role":role.indexOfSelectedItem == 0 ? "viewer" : "editor"])
        }
    }
    private func passwordEditor(id:String?=nil,name:String="") {
        guard let entry=selected else { return };beginEditor(L("密码凭据仅在客户端加密，提交成功后供获授权的成员使用。"))
        let title=field(L("名称"),value:name),password=field(L("新密码"),secure:true)
        if id != nil { password.placeholderString=L("留空保留原密码") }
        editorActions { [weak self] in
            if let id,password.stringValue.isEmpty {
                self?.change(entry.accessID,["op":"rename_item","id":id,"name":title.stringValue]);return
            }
            let item:[String:Any]=["id":id ?? UUID().uuidString.lowercased(),"type":"cred","data":["name":title.stringValue],"secret":["password":password.stringValue]]
            self?.change(entry.accessID,["op":"put","item":item])
        }
    }
    private func publishEditor() {
        guard let entry=selected else { return };beginEditor(L("所选凭据会复制为团队中的独立快照；后续本地修改不会自动发布。硬件密钥与本地私钥路径不能共享。"))
        let popup=NSPopUpButton()
        for type in ["cred","key"] {
            for object in Vault.shared.list(type) {
                defer { hb_obj_free(object) };let id=hb_obj_id(object).str
                guard !id.hasPrefix("team:") else { continue }
                if type == "key", !["ed25519","rsa","ecdsa"].contains(KeyStorage.kind(of:object)) { continue }
                popup.addItem(withTitle:hb_obj_get_str(object,"name").str+" · "+(type == "cred" ? L("密码") : L("SSH 密钥")))
                popup.lastItem?.representedObject=id
            }
        }
        add(formLabeledGroup(L("本地凭据"),input:formField(popup)),to:editor)
        editorActions(L("发布快照")) { [weak self] in
            guard let self,let id=popup.selectedItem?.representedObject as? String else { return }
            self.perform { self.service.publish(entry.accessID,credentialID:id,completion:$0) }
        }
    }
    private func renameEditor() {
        guard let entry=selected else { return };beginEditor(L("修改团队库名称"));let name=field(L("名称"),value:entry.name)
        editorActions { [weak self] in self?.change(entry.accessID,["op":"rename","name":name.stringValue]) }
    }
    private func itemNameEditor(id:String,name:String) {
        guard let entry=selected else { return };beginEditor(L("修改团队密钥名称"));let title=field(L("名称"),value:name)
        editorActions { [weak self] in self?.change(entry.accessID,["op":"rename_item","id":id,"name":title.stringValue]) }
    }
    private func confirm(_ message:String,_ action:@escaping ()->Void) {
        beginEditor(message);editorActions(L("确认"),style:.danger,action)
    }
}
