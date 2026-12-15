import AppKit
import HarborKit

struct CollaborationMemberDrag:Codable {
    static let type=NSPasteboard.PasteboardType("dev.harbor.collaboration.member")
    let channel:UUID,member:UUID
}

final class CollaborationMemberPool:NSScrollView {
    private let fade=CAGradientLayer()
    private var observer:NSObjectProtocol?
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer=true; layer?.mask=fade
        contentView.postsBoundsChangedNotifications=true
        observer=NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:contentView,queue:.main) { [weak self] _ in self?.updateFade() }
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    override func layout() { super.layout(); updateFade() }
    private func updateFade() {
        let remaining=(documentView?.frame.maxX ?? 0)-contentView.bounds.maxX
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fade.frame=bounds; fade.startPoint = .init(x:0,y:0.5); fade.endPoint = .init(x:1,y:0.5)
        fade.colors=[NSColor.black.cgColor,NSColor.black.cgColor,(remaining>1 ? NSColor.clear : NSColor.black).cgColor]
        fade.locations=[0,NSNumber(value:max(0,1-24/max(1,bounds.width))),1]
        CATransaction.commit()
    }
}

final class CollaborationMemberChip:HBtn,NSDraggingSource {
    private let payload:CollaborationMemberDrag
    private let bound:Bool
    private var lastState:AgentAvailability?
    private var lastRemaining:TimeInterval?
    var memberID:UUID { payload.member }
    var onPermissionRequest:(()->Void)?
    private var statusRect:NSRect {
        let x=(bounds.width-measuredTextSize.width-contentIconSize-6)/2
        return .init(x:x-3,y:0,width:contentIconSize+6,height:bounds.height)
    }
    func activate(at point:NSPoint) {
        guard bounds.contains(point) else { return }
        if icon == "lock",statusRect.contains(point),let onPermissionRequest {
            onPermissionRequest()
        } else { performClick(nil) }
    }
    func updateStatus(_ observation:AgentAvailability?,at now:Date) {
        let state=bound ? (observation ?? AgentAvailability()) : nil
        let remaining=state?.cooldown.availableAt.map { max(0,ceil($0.timeIntervalSince(now))) }
        guard icon == nil || state != lastState || remaining != lastRemaining else { return }
        lastState=state
        lastRemaining=remaining
        let marker:(String,String)
        if let state {
            if !state.connected || state.input == .ended { marker=("plug","text3") }
            else if state.remoteOrderingGap == true { marker=("clock","amber") }
            else if state.input == .permission { marker=("lock","red") }
            else if state.paused || state.cooldown.active(at:now) { marker=("clock","amber") }
            else if !state.agentVerified || state.input == .unknown { marker=("terminal","text2") }
            else if state.input == .working { marker=("refresh","blue") }
            else { marker=("check","green") }
        } else { marker=("user","text3") }
        if icon != marker.0 { icon=marker.0 }
        if iconTintToken != marker.1 { iconTintToken=marker.1 }
        let status=state.map { CollaborationMemberAvailability.text($0,at:now) } ?? L("计划成员 · 尚未绑定终端")
        let text=titleText+"\n"+status+(marker.0 == "lock" ? "\n"+L("点击锁图标查看原终端") : "")
        if toolTip != text {
            toolTip=text
            setAccessibilityHelp(status)
            setAccessibilityValue(status)
        }
    }
    init(name:String,channel:UUID,member:UUID,bound:Bool) {
        self.bound=bound
        payload = .init(channel:channel,member:member)
        super.init(frame:.zero); titleText=name; style = .gray; configureChrome(); layer?.cornerRadius=16; constrainToContent(minimumWidth:96)
    }
    required init?(coder:NSCoder) { nil }
    override func mouseDown(with event:NSEvent) {
        guard let window else { return }
        let origin=convert(event.locationInWindow,from:nil)
        while let next=window.nextEvent(matching:[.leftMouseDragged,.leftMouseUp],until:.distantFuture,inMode:.eventTracking,dequeue:true) {
            let point=convert(next.locationInWindow,from:nil)
            if next.type == .leftMouseUp { activate(at:point); return }
            guard hypot(point.x-origin.x,point.y-origin.y)>=4 else { continue }
            guard let data=try? JSONEncoder().encode(payload) else { return }
            let pasteboard=NSPasteboardItem(); pasteboard.setData(data,forType:CollaborationMemberDrag.type)
            let item=NSDraggingItem(pasteboardWriter:pasteboard)
            let icon=NSImage(size:bounds.size,flipped:false) { [weak self] rect in
                guard let self else { return false }
                let text=self.titleText as NSString
                text.draw(in:rect.insetBy(dx:6,dy:5),withAttributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:Theme.color("text")]); return true
            }
            item.setDraggingFrame(bounds,contents:icon)
            beginDraggingSession(with:[item],event:next,source:self).animatesToStartingPositionsOnCancelOrFail=true
            return
        }
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .copy : [] }
    func ignoreModifierKeys(for session:NSDraggingSession) -> Bool { true }
}
