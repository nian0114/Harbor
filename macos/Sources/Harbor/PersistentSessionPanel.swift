import AppKit
import HarborKit
import CHarbor

enum PersistentSessionPanel {
    struct Entry: Decodable {
        let id:String, device:String?, attached:Bool, ended:Bool, paused:Bool, pid:Int
        static func parse(_ text:String) -> [Entry] {
            text.split(separator:"\n").compactMap { line in
                guard let item = try? JSONDecoder().decode(Entry.self,from:Data(line.utf8)),
                      PersistentSessionIdentity.valid(item.id), !item.ended else { return nil }
                return item
            }.sorted { $0.id < $1.id }
        }
        func title(local:String) -> String {
            var name = L("未知设备")
            if let device,device.count == 8,PersistentSessionIdentity.valid(device) {
                name = device == local ? L("本机") : String(format:L("设备 %@"),device)
            }
            let state = attached ? L("已连接") : L("已脱离")
            return [name,state,paused ? L("输出已暂停") : nil,"PID \(pid)",String(id.prefix(8))]
                .compactMap { $0 }.joined(separator:" · ")
        }
    }
    static func choose(_ text:String,local:String,in parent:NSWindow?,reply:@escaping(String?) -> Void) {
        let items = Entry.parse(text)
        guard !items.isEmpty else { reply("new");return }
        guard let parent else { reply(nil);return }
        let modal = HModal(title:L("选择持久会话"),icon:"term",width:540)
        let picker = NSPopUpButton()
        picker.setAccessibilityIdentifier("persistent-session-picker")
        for item in items {
            let row = NSMenuItem(title:item.title(local:local),action:nil,keyEquivalent:"")
            row.toolTip = item.id
            picker.menu?.addItem(row)
        }
        picker.selectItem(at:0)
        modal.addBody(formLabeledGroup(L("远端会话"),input:picker))
        var create = false
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("新建独立持久会话"),onClick:{ [weak modal] in
            create = true
            modal?.dismiss(true)
        })
        modal.addFootBtn(L("接管此会话…"),accept:true)
        modal.present(kind:"persistent-picker",in:parent) { [weak parent] accepted in
            guard accepted,let parent else { reply(nil);return }
            if create { reply("new");return }
            guard items.indices.contains(picker.indexOfSelectedItem) else { reply(nil);return }
            let item = items[picker.indexOfSelectedItem]
            let alert = NSAlert()
            alert.messageText = L("接管远端会话？")
            alert.informativeText = item.title(local:local) + "\n" + L("当前控制该会话的窗口或设备将被断开，远端进程继续运行。")
            alert.addButton(withTitle:L("接管"))
            alert.addButton(withTitle:L("取消"))
            DialogRegistry.shared.present(alert:alert,kind:"persistent-takeover",in:parent,requiresExplicitAction:true) {
                reply($0 ? "take:" + item.id : nil)
            }
        }
    }
    static var componentDirectory: URL? {
        guard let resource=Bundle.main.resourceURL else { return nil }
        let directory=resource.appendingPathComponent("PersistentHost",isDirectory:true)
        return FileManager.default.fileExists(atPath:directory.appendingPathComponent("manifest.json").path) ? directory : nil
    }
    static func showComponent(in parent:NSWindow?) {
        guard let directory=componentDirectory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory.appendingPathComponent("manifest.json"),directory.appendingPathComponent("harbor-session-source.tar.gz")])
    }
    static func present(for tab:SSHTab,in parent:NSWindow?) {
        guard let parent,parent.attachedSheet == nil else { return }
        let modal=HModal(title:L("Harbor 持久会话"),icon:"term",width:530)
        modal.addBody(vWrappedLabel(L("关闭标签只脱离，远端进程继续运行。每个新标签有独立会话 ID；恢复已有 ID 不会创建替代 Shell。跨窗口或设备接管需明确确认。"),font:.systemFont(ofSize:12),token:"text2"))
        let id=NSTextField(string:tab.conn.persistentID);id.setAccessibilityIdentifier("persistent-session-id")
        modal.addBody(formLabeledGroup(L("会话 ID"),input:formField(id)))
        let cache=NSPopUpButton();let limits:[UInt64]=[512,1024,2048,4096,16384]
        cache.addItems(withTitles:limits.map { String($0)+" MiB" })
        cache.selectItem(at:limits.firstIndex(of:tab.conn.persistentCacheLimit/1024/1024) ?? 0)
        cache.setAccessibilityIdentifier("persistent-cache-limit")
        modal.addBody(formLabeledGroup(L("远端输出缓存上限"),input:formField(cache)))
        let error=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red");error.hbText="red";modal.addBody(error)
        func action(_ title:String,_ fire:@escaping ()->Void) {
            let button=HBtn(title,style:.gray,sm:true);button.onTap=fire;modal.addBody(button)
        }
        let attach: (Bool) -> Void = { [weak modal,weak tab,weak parent] takeover in
            guard let modal,let tab,let parent else { return }
            let value=id.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            guard PersistentSessionIdentity.valid(value) else { error.stringValue=L("会话 ID 仅允许 1–64 个英文字母、数字、短横线或下划线");modal.refitToContent();return }
            tab.conn.persistentCacheLimit=limits[max(0,cache.indexOfSelectedItem)]*1024*1024
            modal.dismiss(false,afterDismiss:{ [weak tab,weak parent] in
                guard let tab,let parent else { return }
                if takeover {
                    let alert=NSAlert();alert.messageText=L("接管远端会话？")
                    alert.informativeText=L("当前控制该会话的窗口或设备将被断开，远端进程继续运行。")
                    alert.addButton(withTitle:L("接管"));alert.addButton(withTitle:L("取消"))
                    DialogRegistry.shared.present(alert:alert,kind:"persistent-takeover",in:parent,requiresExplicitAction:true) { [weak tab] accepted in
                        guard accepted,let tab,tab.conn.selectPersistentSession(value,takeover:true) else { return };tab.restartPersistentSession()
                    }
                } else if tab.conn.selectPersistentSession(value,takeover:false) { tab.restartPersistentSession() }
            })
        }
        action(L("恢复此会话")) { attach(false) }
        action(L("接管此会话…")) { attach(true) }
        action(L("新建独立持久会话")) { [weak tab,weak modal] in
            modal?.dismiss(false,afterDismiss:{ [weak tab] in tab?.conn.newPersistentSession();tab?.restartPersistentSession() })
        }
        action(L("以标准 SSH 新建连接")) { [weak tab,weak modal] in
            modal?.dismiss(false,afterDismiss:{ [weak tab] in tab?.conn.useStandardSSH();tab?.restartPersistentSession() })
        }
        action(L("终止远端会话并清理输出…")) { [weak tab,weak modal,weak parent] in
            modal?.dismiss(false,afterDismiss:{ [weak tab,weak parent] in
                guard let tab,let parent else { return }
                let alert=NSAlert();alert.messageText=L("终止远端会话？")
                alert.informativeText=L("这会结束该会话中的远端进程并删除恢复缓存。关闭标签本身不会终止远端进程。")
                alert.addButton(withTitle:L("终止会话"));alert.addButton(withTitle:L("取消"))
                DialogRegistry.shared.present(alert:alert,kind:"persistent-stop",in:parent,requiresExplicitAction:true) { [weak tab] accepted in
                    guard accepted,let tab else { return }
                    if let session=tab.session?.sess,hb_session_persistent_stop(session) { return }
                    tab.conn.managePersistentSession(uninstall:false);tab.restartPersistentSession()
                }
            })
        }
        action(L("彻底卸载远端组件…")) { [weak tab,weak modal,weak parent] in
            modal?.dismiss(false,afterDismiss:{ [weak tab,weak parent] in
                guard let tab,let parent else { return }
                let alert=NSAlert();alert.messageText=L("卸载该主机的持久会话组件？")
                alert.informativeText=L("这会终止该远端账号的所有 Harbor 持久会话、删除它们的输出缓存和组件二进制，并将此主机改为标准 SSH。SFTP 文件和其他应用数据不受影响。")
                alert.addButton(withTitle:L("终止所有会话并卸载"));alert.addButton(withTitle:L("取消"))
                DialogRegistry.shared.present(alert:alert,kind:"persistent-uninstall",in:parent,requiresExplicitAction:true) { [weak tab] accepted in
                    guard accepted,let tab else { return }
                    tab.conn.managePersistentSession(uninstall:true);tab.restartPersistentSession()
                }
            })
        }
        modal.addFootBtn(L("复制会话 ID"),onClick:{ [weak tab,weak modal] in
            guard let tab,let modal else { return };ClipboardCopy.publish(tab.conn.persistentID,success:L("已复制 ✓"),from:modal)
        })
        modal.addFootBtn(L("组件源码与校验信息…"),onClick:{ showComponent(in:parent) })
        modal.addFootBtn(L("完成"),accept:false)
        modal.present(kind:"persistent-session",in:parent) { _ in }
    }
}
