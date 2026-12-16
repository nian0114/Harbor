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

extension AgentScreenState {
    var displayText:String {
        switch self {
        case .disconnected: return L("终端已断开")
        case .paused: return L("已手动暂停")
        case .unknown: return L("状态未知")
        case .working: return L("正在处理")
        case .permission: return L("等待权限确认")
        case .prompt: return L("等待输入")
        case .limited: return L("请求受限")
        case .contextFull: return L("上下文已满")
        case .completed: return L("任务已完成")
        }
    }
}

final class CollaborationMemberChip:HBtn,NSDraggingSource {
    private let payload:CollaborationMemberDrag
    private let bound:Bool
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
    func updateScreen(_ state:AgentScreenState?) {
        let marker:(String,String)
        switch state {
        case .disconnected: marker=("plug","text3")
        case .permission: marker=("lock","red")
        case .limited,.contextFull: marker=("clock","amber")
        case .working: marker=("refresh","blue")
        case .completed: marker=("check","green")
        default: marker=bound ? ("terminal","text2") : ("user","text3")
        }
        if icon != marker.0 { icon=marker.0 }
        if iconTintToken != marker.1 { iconTintToken=marker.1 }
        let status=state?.displayText ?? (bound ? L("状态未知") : L("计划成员 · 尚未绑定终端"))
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
