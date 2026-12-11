import AppKit
import HarborKit

/// Native keyboard-accessible menu; items own stable IDs, never borrowed Vault
/// objects. Re-read protocol and dependencies when an item is actually chosen.
final class NewTabMenu: NSObject {
    private weak var window: MainWindow?
    private let menu = NSMenu()
    init(window: MainWindow) {
        self.window = window
        super.init()
        menu.autoenablesItems = false
        add(L("本地终端"), id: "new-tab-local", action: #selector(local))
        add(L("新建工作区…"), id: "new-tab-workspace", action: #selector(workspace))
        add(L("Agent 协作…"),id:"new-tab-collaboration",action:#selector(collaboration))
        menu.addItem(.separator())
        let store = HostStore(); store.reload()
        let hosts = store.hosts.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        for (title, kinds) in [("SSH", [NewTabTargets.Kind.ssh]), ("RDP / VNC", [.rdp, .vnc])] {
            let candidates = hosts.compactMap { host -> (HostRec, NewTabTargets.Kind)? in
                guard let kind = NewTabTargets.kind(of: host, hosts: hosts), kinds.contains(kind) else { return nil }
                return (host, kind)
            }
            let parent = NSMenuItem(title: candidates.isEmpty
                ? String(format: L("%@（暂无可用主机）"), title) : title, action: nil, keyEquivalent: "")
            parent.isEnabled = !candidates.isEmpty
            parent.identifier = NSUserInterfaceItemIdentifier(kinds.first == .ssh ? "new-tab-ssh" : "new-tab-desktop")
            if !candidates.isEmpty {
                let submenu = NSMenu(title: title)
                submenu.autoenablesItems = false
                for (host, kind) in candidates {
                    let item = NSMenuItem(title: host.label + " · " + kind.rawValue.uppercased(),
                        action: #selector(connect(_:)), keyEquivalent: "")
                    item.identifier = NSUserInterfaceItemIdentifier("new-tab-host-" + host.id)
                    item.target = self
                    item.representedObject = [host.id, kind.rawValue]
                    item.toolTip = (host.user.isEmpty ? "" : host.user + "@") + host.address + ":\(host.port)"
                    submenu.addItem(item)
                }
                parent.submenu = submenu
            }
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        add(L("串口终端"),id:"new-tab-serial",action:#selector(serial))
    }
    private func add(_ title: String, id: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self; item.identifier = NSUserInterfaceItemIdentifier(id)
        menu.addItem(item)
    }
    func present(relativeTo button: NSView) { menu.popUp(positioning: nil, at: .zero, in: button) }
    @objc private func local() { window?.newLocalTab() }
    @objc private func collaboration() { DispatchQueue.main.async { [weak window] in window?.newCollaboration() } }
    @objc private func serial() {
        DispatchQueue.main.async { [weak window] in window?.showSerialForm() }
    }
    @objc private func workspace() {
        DispatchQueue.main.async { [weak window] in window?.openWorkspacePicker() }
    }
    @objc private func connect(_ item: NSMenuItem) {
        guard let window, let choice = item.representedObject as? [String], choice.count == 2 else { return }
        let store = HostStore(); store.reload()
        guard let host = store.hosts.first(where: { $0.id == choice[0] }),
              NewTabTargets.kind(of: host, hosts: store.hosts)?.rawValue == choice[1] else {
            terminalInputFeedback(L("主机已变更或不可用，请重新选择"), in: window.content)
            return
        }
        window.openSSH(hostId: host.id, quickTarget: nil, title: host.label)
    }
}
