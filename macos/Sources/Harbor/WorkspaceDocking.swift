import AppKit
import HarborKit

/// App-local drag only: no clipboard, session serialization or cross-process pasteboard.
final class WorkspaceDockPreview: NSView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        layer?.backgroundColor = Theme.accentColor.color.withAlphaComponent(0.18).cgColor
        layer?.borderColor = Theme.accentColor.color.withAlphaComponent(0.75).cgColor
        layer?.borderWidth = 2; layer?.cornerRadius = 8
        setAccessibilityIdentifier("workspace-dock-preview")
    }
    required init?(coder:NSCoder) { nil }
}

extension MainWindow {
    static func dockZone(point:NSPoint,rect:NSRect,center:Bool) -> WsModel.Dock {
        let x=(point.x-rect.minX)/max(1,rect.width), y=(point.y-rect.minY)/max(1,rect.height)
        if center && x > 0.28 && x < 0.72 && y > 0.28 && y < 0.72 { return .center }
        return [(x,WsModel.Dock.left),(1-x,.right),(1-y,.top),(y,.bottom)].min { $0.0 < $1.0 }!.1
    }
    private func showDock(_ rect:NSRect,zone:WsModel.Dock = .center) {
        guard let root = contentView else { return }
        var box = rect
        switch zone {
        case .left: box.size.width /= 2
        case .right: box.size.width /= 2; box.origin.x += box.width
        case .bottom: box.size.height /= 2
        case .top: box.size.height /= 2; box.origin.y += box.height
        case .center: break
        }
        dockPreview.frame=root.convert(box,from:nil).insetBy(dx:3,dy:3)
        root.addSubview(dockPreview,positioned:.above,relativeTo:nil)
    }
    func cancelDocking() { dockCancelled = true; dockPreview.removeFromSuperview() }

    func dragPane(from workspace:Workspace,id:UUID,event:NSEvent,ended:Bool) {
        defer { if ended { dockPreview.removeFromSuperview(); dockCancelled = false } }
        guard !dockCancelled, workspace.paneCount > 1,
              tabs.contains(where: { ($0 as? WsTab)?.ws === workspace }) else { return }
        let point=event.locationInWindow, stripRect=strip.convert(strip.bounds,to:nil)
        if stripRect.contains(point) {
            if ended { detachPane(from:workspace,id:id) } else { showDock(stripRect) }
        } else if let (target,rect)=workspace.paneAt(point), target != id {
            let zone=Self.dockZone(point:point,rect:rect,center:true)
            if ended { _ = workspace.dockPane(id,beside:target,zone:zone); strip.reloadMetadata() }
            else { showDock(rect,zone:zone) }
        } else { dockPreview.removeFromSuperview() }
    }

    /// True consumes a valid merge target; false leaves ordinary tab reorder available.
    func dragTerminalTab(_ id:UUID,event:NSEvent,ended:Bool) -> Bool {
        defer { if ended { dockPreview.removeFromSuperview(); dockCancelled = false } }
        guard !dockCancelled,let source=tabs.first(where: { $0.id == id }) as? WsTab,
              source.ws.paneCount == 1, source.ws.focusedLeaf?.session != nil else {
            dockPreview.removeFromSuperview(); return false
        }
        let point=event.locationInWindow
        if let target=strip.tabAt(point),target.id != id,let ws=target as? WsTab,ws.ws.model.canSplit {
            if ended { _ = mergeTerminalTab(id,into:target.id) }
            else if let rect=strip.rectForTab(target.id) { showDock(rect) }
            return true
        }
        if tabs.indices.contains(selTab),let target=tabs[selTab] as? WsTab,target.id != id,
           target.ws.model.canSplit,let (pane,rect)=target.ws.paneAt(point) {
            let zone=Self.dockZone(point:point,rect:rect,center:false)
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
              src.ws.paneCount == 1,dst.ws.model.canSplit,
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
    func detachPane(from workspace:Workspace,id:UUID) {
        guard workspace.paneCount > 1,let leaf=workspace.takePane(id) else { return }
        let tab=WsTab(leaf:leaf)
        appendTransferredTab(tab)
        // The source wrapper automatically exposes single-terminal chrome at one leaf.
        applySettings(); tab.ws.layoutNow()
    }
}
