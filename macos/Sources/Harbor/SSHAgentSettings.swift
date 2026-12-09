import AppKit
import CHarbor
import HarborKit

enum SSHAgentSettings {
    static func present(in parent: NSWindow?) {
        guard let parent,parent.attachedSheet == nil else { return }
        let service = SSHAgentService.shared
        let modal = HModal(title:"SSH Agent",icon:"key")
        let enabled = VSwitch(frame:.zero); enabled.setOn(service.preferences.enabled)
        enabled.setAccessibilityIdentifier("agent-enabled")
        modal.addBody(formToggleRow(L("启用 Harbor SSH Agent"),detail:L("仅向外部程序提供下方选中的密钥；退出 Harbor 时停止。"),toggle:enabled))
        let status = vWrappedLabel(service.status,font:.systemFont(ofSize:12),token:"text2")
        status.setAccessibilityIdentifier("agent-status"); modal.addBody(status)
        let observer = NotificationCenter.default.addObserver(forName:SSHAgentService.changed,object:nil,queue:.main) { _ in
            status.stringValue = service.status; modal.refitToContent()
        }
        let column = VFlippedStack(); column.orientation = .vertical; column.alignment = .leading; column.spacing = 10
        var switches: [(String,VSwitch)] = []
        let selected = Set(service.preferences.keyIDs)
        let keys = Vault.shared.list("key")
        for key in keys {
            defer { hb_obj_free(key) }
            let id = hb_obj_id(key).str
            let toggle = VSwitch(frame:.zero); toggle.setOn(selected.contains(id))
            let supported = KeyStorage.kind(of:key) != "ed25519-sk"
            toggle.isEnabled = supported; toggle.setAccessibilityIdentifier("agent-key-"+id)
            let detail = supported ? hb_obj_get_str(key,"fingerprint").str : L("安全密钥暂不通过 SSH Agent 导出")
            let row = formToggleRow(hb_obj_get_str(key,"name").str,detail:detail,toggle:toggle)
            column.addArrangedSubview(row); row.widthAnchor.constraint(equalTo:column.widthAnchor).isActive = true
            switches.append((id,toggle))
        }
        if keys.isEmpty { column.addArrangedSubview(vWrappedLabel(L("请先在凭据库添加 SSH 密钥"),font:.systemFont(ofSize:12),token:"text2")) }
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        column.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = column
        column.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(equalToConstant:min(240,max(50,CGFloat(keys.count)*66))).isActive = true
        modal.addBody(scroll)
        let errorLabel = vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); errorLabel.hbText = "red"; modal.addBody(errorLabel)
        modal.addFootBtn(L("复制连接命令"),onClick:{
            guard let path = service.socketPath else { errorLabel.stringValue = L("请先启用并启动 SSH Agent"); return }
            ClipboardCopy.publish("export SSH_AUTH_SOCK='"+path+"'",success:L("已复制 ✓"),from:modal)
        })
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("保存"),style:.primary,accept:true,onClick:{ [weak modal] in
            guard let modal else { return }
            var choices = SSHAgentPreferences(); choices.enabled = enabled.isOn
            choices.keyIDs = switches.filter { $0.1.isOn && $0.1.isEnabled }.map(\.0)
            do {
                try choices.save(in:Vault.shared.dataDir)
                modal.dismiss(true,afterDismiss:{ service.reload() })
            } catch { errorLabel.stringValue = L("无法保存 SSH Agent 设置"); modal.refitToContent() }
        })
        modal.present(kind:"ssh-agent",in:parent) { _ in NotificationCenter.default.removeObserver(observer) }
    }
}
