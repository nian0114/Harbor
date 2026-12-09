import AppKit
import HarborKit

extension MainWindow {
    /// Drag guides and transparent overlay gaps pass through normal root hit testing.
    /// Only the actual covered point blocks docking, not every point in a host's frame.
    func isDockPointCovered(_ point:NSPoint) -> Bool {
        if attachedSheet != nil { return true }
        guard let hit=WindowOverlay.hit(in:self,at:point),let root=contentView else { return false }
        if hit === root || hit === content || hit.isDescendant(of:content) { return false }
        if let chrome=strip.superview as? WindowChromeBar,hit === chrome || hit.isDescendant(of:chrome) { return false }
        return true
    }
    static func dockZone(point:NSPoint,rect:NSRect,center:Bool) -> WsModel.Dock {
        let x=(point.x-rect.minX)/max(1,rect.width), y=(point.y-rect.minY)/max(1,rect.height)
        if center && x > 0.28 && x < 0.72 && y > 0.28 && y < 0.72 { return .center }
        return [(x,WsModel.Dock.left),(1-x,.right),(1-y,.top),(y,.bottom)].min { $0.0 < $1.0 }!.1
    }
    private func showDock(_ rect:NSRect,zone:WsModel.Dock = .center) {
        guard let root = contentView else { return }
        let box = WorkspaceDockPreview.targetFrame(rect,zone:zone)
        dockPreview.move(to:root.convert(box,from:nil),animated:dockPreview.superview === root)
        if dockPreview.superview !== root { root.addSubview(dockPreview,positioned:.above,relativeTo:nil) }
    }
    func beginPaneDrag(from workspace:Workspace,id:UUID) {
        guard workspace.paneCount>1,tabs.contains(where:{ ($0 as? WsTab)?.ws === workspace }),
              let source = workspace.pages[id]?.view.superview as? WorkspacePaneView else { return }
        paneDropCovered = false
        paneDragFeedback.begin(source:source);workspaceDragCursor.begin(in:self);dockCancelled = false
    }
    func cancelDocking() {
        dockCancelled = true;paneDropCovered = false;workspaceDragCursor.clear();paneDragFeedback.clear();tabDragGhost.removeFromSuperview()
        (strip.superview as? WindowChromeBar)?.setPaneDropActive(false)
        strip.cancelDragTracking();dockPreview.removeFromSuperview()
    }
    /// Switching to a window drop clears local merge guides without cancelling
    /// the original tab cell's captured mouse sequence.
    func clearTabDockPresentation() {
        strip.setTerminalMergeTarget(nil)
        tabDragGhost.removeFromSuperview(); dockPreview.removeFromSuperview()
    }

    func dragPane(from workspace:Workspace,id:UUID,event:NSEvent,ended:Bool) {
        let chrome = strip.superview as? WindowChromeBar
        defer { if ended { workspaceDragCursor.clear();chrome?.setPaneDropActive(false);paneDragFeedback.clear();dockPreview.removeFromSuperview();dockCancelled = false;paneDropCovered = false } }
        guard !dockCancelled, workspace.paneCount > 1,
              tabs.contains(where: { ($0 as? WsTab)?.ws === workspace }),let leaf = workspace.pages[id] else {
            workspaceDragCursor.clear();chrome?.setPaneDropActive(false);paneDragFeedback.clear();dockPreview.removeFromSuperview();return
        }
        if !ended { workspaceDragCursor.update() }
        let point=event.locationInWindow,detachReady = chrome?.acceptsPaneDetach(at:event.locationInWindow) == true
        // The prototype evaluates the detach strip before body hit testing.
        // A covered last move must not become a body drop just because its menu closed before mouse-up.
        let covered = attachedSheet != nil || (!detachReady && isDockPointCovered(point))
        let blocked = covered || (ended && paneDropCovered)
        if !ended { paneDropCovered = covered }
        if !ended { chrome?.setPaneDropActive(detachReady && !blocked) }
        var hint = WorkspaceDragGhost.Hint.move
        if blocked {
            dockPreview.removeFromSuperview()
        } else if detachReady {
            dockPreview.removeFromSuperview()
            if ended { detachPane(from:workspace,id:id) } else { hint = .detach }
        } else if let (target,rect)=workspace.paneAt(point), target != id {
            let zone=Self.dockZone(point:point,rect:rect,center:true)
            if ended { _ = workspace.dockPane(id,beside:target,zone:zone); strip.reloadMetadata() }
            else { hint = .dock(zone);showDock(rect,zone:zone) }
        } else { dockPreview.removeFromSuperview() }
        if !ended,let root = contentView {
            paneDragFeedback.ghost.setContent(title:leaf.wsDragTitle,hint:hint)
            paneDragFeedback.ghost.present(in:root,at:root.convert(point,from:nil))
        }
    }

    func canDragTerminalTab(_ id:UUID) -> Bool {
        Self.terminalTabDragIsEligible(id,tabs:tabs)
    }
    static func terminalTabDragIsEligible(_ id:UUID,tabs:[TermTab]) -> Bool {
        guard let source = tabs.first(where:{ $0.id == id }) as? WsTab else { return false }
        return !source.ws.isWorkspace && source.ws.focusedLeaf?.session != nil && tabs.contains(where:{ $0.id != id && $0 is WsTab })
    }
    /// True consumes a merge target or a covered point; false leaves ordinary tab reorder available.
    func dragTerminalTab(_ id:UUID,event:NSEvent,ended:Bool) -> Bool {
        defer { if ended { workspaceDragCursor.clear();strip.setTerminalMergeTarget(nil);strip.setTerminalDragSource(nil);tabDragGhost.removeFromSuperview();dockPreview.removeFromSuperview();dockCancelled = false } }
        guard !dockCancelled,canDragTerminalTab(id),let source=tabs.first(where: { $0.id == id }) as? WsTab else {
            workspaceDragCursor.clear();strip.setTerminalMergeTarget(nil);strip.setTerminalDragSource(nil)
            tabDragGhost.removeFromSuperview();dockPreview.removeFromSuperview();return false
        }
        if !ended { strip.setTerminalDragSource(id);workspaceDragCursor.begin(in:self) }
        let point=event.locationInWindow
        var hint = WorkspaceDragGhost.Hint.tabMove
        defer {
            if !ended,let root = contentView {
                tabDragGhost.setContent(title:source.title,hint:hint)
                tabDragGhost.present(in:root,at:root.convert(point,from:nil))
            }
        }
        if isDockPointCovered(point) {
            strip.setTerminalMergeTarget(nil);dockPreview.removeFromSuperview();return true
        }
        if let target=strip.tabAt(point),target.id != id,let ws=target as? WsTab,ws.ws.model.canSplit {
            hint = .merge(target.title,workspace:ws.ws.isWorkspace)
            dockPreview.removeFromSuperview()
            if ended { _ = mergeTerminalTab(id,into:target.id) }
            else { strip.setTerminalMergeTarget(target.id) }
            return true
        }
        strip.setTerminalMergeTarget(nil)
        if tabs.indices.contains(selTab),let target=tabs[selTab] as? WsTab,target.id != id,
           target.ws.model.canSplit,let (pane,rect)=target.ws.paneAt(point) {
            let zone=Self.dockZone(point:point,rect:rect,center:false)
            hint = .tabDock(zone)
            if ended { _ = mergeTerminalTab(id,into:target.id,beside:pane,zone:zone) }
            else { showDock(rect,zone:zone) }
            return true
        }
        dockPreview.removeFromSuperview(); return false
    }

    @discardableResult
    func mergeTerminalTab(_ sourceID:UUID,into destinationID:UUID,beside pane:UUID? = nil,zone:WsModel.Dock = .right) -> Bool {
        guard sourceID != destinationID,
              let src=tabs.first(where: { $0.id == sourceID }) as? WsTab,
              let dst=tabs.first(where: { $0.id == destinationID }) as? WsTab,
              !src.ws.isWorkspace,dst.ws.model.canSplit,
              let leaf=src.ws.focusedLeaf, leaf.session != nil,
              let target=pane ?? dst.ws.model.focused.leafId,dst.ws.model.leaf(target) != nil else { return false }
        guard let moving=src.ws.takePane(leaf.wsLeafId) else { return false }
        // All target invariants are checked synchronously before the ownership handoff.
        guard dst.ws.insertPane(moving,beside:target,zone:zone == .center ? .right : zone) else { return false }
        src.onChange = nil; src.view.removeFromSuperview(); tabs.removeAll { $0.id == sourceID }
        strip.tabs=tabs
        if let index=tabs.firstIndex(where: { $0.id == destinationID }) { select(index) }
        applySettings(); dst.ws.layoutNow(); return true
    }
    /// An empty choice has no terminal to transfer. Use normal pane closure
    /// so it cannot escape into a new, unconnected top-level session tab.
    static func takeDetachedPaneTab(from workspace:Workspace,id:UUID) -> WsTab? {
        guard workspace.paneCount > 1,let leaf=workspace.pages[id] else { return nil }
        if leaf is WorkspacePickerTab { _ = workspace.closeLeaf(id);return nil }
        guard let moving=workspace.takePane(id) else { return nil }
        return WsTab(leaf:moving)
    }
    func detachPane(from workspace:Workspace,id:UUID) {
        guard let tab=Self.takeDetachedPaneTab(from:workspace,id:id) else { return }
        appendTransferredTab(tab)
        // Removal demotes a surviving real terminal; a lone picker stays a Workspace.
        applySettings(); tab.ws.layoutNow()
    }
}
