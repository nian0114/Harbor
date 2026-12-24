import AppKit
import CHarbor
import HarborKit

enum SessionRestoration {
    static func capturePane(_ leaf:TermTab) -> SessionLayout.Pane? {
        if leaf is WorkspacePickerTab { return .init(id:leaf.wsLeafId,kind:.picker,title:leaf.title) }
        if let ssh = leaf as? SSHTab {
            let target = ssh.conn.quickTarget.flatMap(SSHQuickTarget.init)?.canonical
            guard ssh.conn.hostId != nil || target != nil else { return nil }
            return .init(id:leaf.wsLeafId,kind:.ssh,hostID:ssh.conn.hostId,quickTarget:target,
                cwd:leaf.session?.currentDirectory ?? leaf.restorationSource?.cwd,title:leaf.generatedTitleForSnapshot,customTitle:leaf.customTitle,
                persistent:ssh.conn.persistentReference)
        }
        if let agent=leaf as? AgentTermTab {
            return .init(id:leaf.wsLeafId,kind:.local,cwd:leaf.session?.currentDirectory ?? leaf.initialWorkingDirectory,
                         title:leaf.generatedTitleForSnapshot,customTitle:leaf.customTitle,agent:.init(channel:agent.channel,memberID:agent.memberID))
        }
        guard type(of:leaf) == TermTab.self,leaf.term != nil else { return nil }
        return .init(id:leaf.wsLeafId,kind:.local,hostID:leaf.originatingHostID,
            cwd:leaf.session?.currentDirectory ?? leaf.initialWorkingDirectory,title:leaf.generatedTitleForSnapshot,customTitle:leaf.customTitle)
    }
    static func capture(_ tab:TermTab) -> SessionLayout.Tab? {
        if let desktop = tab as? DesktopTab { return desktop.layoutForRestoration() }
        let leaves = (tab as? WsTab)?.ws.leavesList ?? [tab]
        let panes = leaves.compactMap(capturePane)
        guard !panes.isEmpty,panes.count == leaves.count else { return nil }
        let split = (tab as? WsTab)?.ws.model.layoutSnapshot ?? .init(paneID:panes[0].id)
        let focused = (tab as? WsTab)?.ws.model.focused.leafId ?? panes[0].id
        let kind:SessionLayout.Kind = (tab as? WsTab)?.ws.isWorkspace != true && panes.count == 1 && panes[0].kind != .picker ? panes[0].kind : .workspace
        let result = SessionLayout.Tab(id:tab.id,kind:kind,title:tab.generatedTitleForSnapshot,customTitle:tab.customTitle,
            panes:panes,split:split,focusedPaneID:focused,collaboration:(tab as? WsTab)?.collaboration != nil ? true : nil)
        guard (try? result.validate()) != nil else { return nil }
        return result
    }
    static func restore(_ saved:SessionLayout.Tab,in window:MainWindow) throws -> TermTab {
        try saved.validate()
        let result: TermTab
        if saved.kind == .rdp || saved.kind == .vnc {
            guard let id = saved.hostID,let object = Vault.shared.get(id) else { throw SessionLayoutError.invalid }
            defer { hb_obj_free(object) }
            guard !hb_obj_tombstone(object),hb_obj_get_str(object,"proto").str == saved.kind.rawValue else { throw SessionLayoutError.invalid }
            let desktop = DesktopTab(hostId:id,title:saved.title)
            if let remote = saved.remote {
                _ = desktop.applyRemoteSettings(remote.settings)
                desktop.restorePresentation(remote.mode)
                if remote.passthrough { desktop.performRemoteCommand("pass") }
                if remote.viewOnly == true { desktop.performRemoteCommand("readonly") }
                if remote.originalSize == true { desktop.performRemoteCommand("fit") }
            }
            desktop.deferSessionStart(); result = desktop
        } else {
            let leaves = try saved.panes.map { pane -> TermTab in
                let leaf: TermTab
                switch pane.kind {
                case .picker: leaf = WorkspacePickerTab()
                case .local:
                    if let reference=pane.agent {
                        let directory=Vault.shared.dataDir.appendingPathComponent("collaboration/"+reference.channel.uuidString.lowercased())
                        guard let graph=try CollaborationBoardStorage(directory:directory).read()?.engine.graph,
                              graph.id == reference.channel,let member=graph.members.first(where:{ $0.id == reference.memberID }),
                              member.binding == .init(tabID:saved.id,paneID:pane.id),member.launch.hostID == nil else { throw SessionLayoutError.invalid }
                        leaf=AgentTermTab(channel:reference.channel,member:member)
                    } else { leaf = TermTab.local(rows:24,cols:80); leaf.originatingHostID = pane.hostID }
                case .ssh:
                    if let id = pane.hostID {
                        guard let object = Vault.shared.get(id) else { throw SessionLayoutError.invalid }
                        defer { hb_obj_free(object) }
                        guard !hb_obj_tombstone(object),hb_obj_get_str(object,"proto").str == "ssh" else { throw SessionLayoutError.invalid }
                    } else {
                        guard let raw = pane.quickTarget,SSHQuickTarget(raw)?.canonical == raw else { throw SessionLayoutError.invalid }
                    }
                    let ssh = SSHTab(hostId:pane.hostID,quickTarget:pane.quickTarget,window:window,title:pane.title)
                    if let reference = pane.persistent { ssh.conn.restorePersistentSession(reference) }
                    leaf = ssh
                default: throw SessionLayoutError.invalid
                }
                leaf.adoptPaneIdentity(pane.id); leaf.restoreTitle(generated:pane.title,custom:pane.customTitle)
                if pane.kind != .picker { leaf.deferSessionStart(source:pane) }
                return leaf
            }
            guard let split = saved.split else { throw SessionLayoutError.invalid }
            let model = try WsModel(layout:split,focusedPaneID:saved.focusedPaneID)
            result = WsTab(restoring:leaves,model:model,title:saved.title,workspaceMode:saved.kind == .workspace)
        }
        result.adoptEmptyTabIdentity(saved.id); result.restoreTitle(generated:saved.title,custom:saved.customTitle)
        if saved.collaboration == true,let workspace=result as? WsTab { try workspace.enableCollaboration() }
        return result
    }
    /// Explicit reopen may start visible Local shells together. Authentication
    /// remains confined to the focused SSH pane; background peers stay gated.
    static func activateReopened(_ tab:TermTab) {
        if let workspace = tab as? WsTab {
            if workspace.collaboration?.view.isHidden == false { return }
            for leaf in workspace.ws.leavesList where leaf.restorationSource?.kind == .local { leaf.activateRestoredSession() }
            workspace.ws.focusedLeaf?.activateRestoredSession()
        } else { tab.activateRestoredSession() }
    }
    /// Startup only: the current window's focused SSH pane/desktop may try batch
    /// attempt. Background panes/tabs and design overlays keep their gates.
    static func activateFocusedWithoutInteraction(_ tab:TermTab) {
        if let desktop=tab as? DesktopTab { _=desktop.restoreWithoutInteraction(); return }
        guard let workspace=tab as? WsTab,workspace.collaboration?.view.isHidden != false,
              let ssh=workspace.ws.focusedLeaf as? SSHTab else { return }
        _=ssh.restoreWithoutInteraction()
    }
    static func pendingLeaves(in window:MainWindow) -> [TermTab] {
        window.tabs.flatMap { tab -> [TermTab] in
            if let workspace=tab as? WsTab {
                guard workspace.collaboration?.view.isHidden != false else { return [] }
                return workspace.ws.leavesList.filter(\.restorationPending)
            }
            return tab.restorationPending ? [tab] : []
        }
    }
    /// The explicit batch action does not route authentication into background
    /// sheets or replace the dedicated launch action on a restored Agent.
    @discardableResult static func connectAllWithoutInteraction(in window:MainWindow) -> Int {
        var attempts=0
        for leaf in pendingLeaves(in:window) {
            if let ssh=leaf as? SSHTab { if ssh.restoreWithoutInteraction() { attempts += 1 } }
            else if let desktop=leaf as? DesktopTab { if desktop.restoreWithoutInteraction() { attempts += 1 } }
            else if type(of:leaf) == TermTab.self,leaf.activateRestoredSession() { attempts += 1 }
        }
        return attempts
    }
}

extension MainWindow {
    var closedSessionStack: ClosedSessionStack { (NSApp.delegate as? App)?.closedSessions ?? localClosedSessions }
    @discardableResult func installRestoredTab(_ saved:SessionLayout.Tab,at index:Int) throws -> TermTab {
        guard !tabs.contains(where:{ $0.id == saved.id }) else { throw SessionLayoutError.invalid }
        let tab = try SessionRestoration.restore(saved,in:self)
        let previous = suspendsRestoredActivation; suspendsRestoredActivation = true
        defer { suspendsRestoredActivation = previous }
        let index = min(tabs.count,max(2,index))
        tabs.insert(tab,at:index)
        tab.onChange = { [weak self] in self?.strip.scheduleMetadataRefresh() }
        applySettings()
        strip.tabs = tabs; select(index)
        (tab as? WsTab)?.ws.layoutNow()
        return tab
    }
    @discardableResult func reopenClosedTab() -> Bool {
        guard let entry = closedSessionStack.latest else {
            terminalInputFeedback(L("没有最近关闭的标签页"),in:content); return false
        }
        let target = (NSApp.delegate as? App)?.mainWindows.first { $0.sessionLayoutID == entry.windowID } ?? self
        do {
            let tab = try target.installRestoredTab(entry.tab,at:entry.index)
            closedSessionStack.consumeLatest()
            if target.isMiniaturized { target.deminiaturize(nil) }
            target.makeKeyAndOrderFront(nil)
            SessionRestoration.activateReopened(tab); target.restoreFocusToTab()
            return true
        } catch {
            terminalInputFeedback(L("无法恢复会话：关联主机已删除或配置已变更"),in:content); return false
        }
    }
}
