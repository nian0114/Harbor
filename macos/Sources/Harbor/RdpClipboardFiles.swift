import AppKit
import CHarbor
import HarborKit

/// One shared pill follows the latest send or receive operation. Outbound SENT
/// confirms provided bytes; inbound COMPLETE confirms an actual local file.
final class RdpClipboardFiles {
    enum State { case preparing,waiting,providing,provided,cancelling,cancelled,failed }
    private let surface:()->NSView?
    private let submit:([URL],RdSession)->UInt64,cancelTransfer:(UInt64,RdSession)->Void
    private weak var session:RdSession?
    private var timeout:Timer?,pill:NSView?,label:NSTextField?,progress:TransferProgressView?,button:HBtn?
    private var count=0,names="",error="",cancelRequested=false,timedOut=false
    private(set) var id:UInt64?,state:State = .preparing,done:UInt64=0,total:UInt64=0
    private var pasteboardVersion:Int?
    private var receiving=false,receiveCancel:((UInt64,RdSession)->Void)?
    init(surface:@escaping ()->NSView?,submit:@escaping ([URL],RdSession)->UInt64 = { $1.clipboardFiles($0) },cancel:@escaping (UInt64,RdSession)->Void = { $1.cancelClipboardFiles($0) }) {
        self.surface=surface;self.submit=submit;cancelTransfer=cancel
    }
    deinit { invalidate() }
    var finished:Bool { [.provided,.cancelled,.failed].contains(state) }
    func permitsTextForwarding(changeCount:Int) -> Bool {
        guard let version=pasteboardVersion else { return true }
        if version == changeCount { return false }; pasteboardVersion=nil; return true
    }
    func permitExplicitTextForwarding() { pasteboardVersion=nil }
    @discardableResult func drop(_ urls:[URL],session:RdSession) -> Bool {
        guard let surface=surface(),!urls.isEmpty,urls.count<=64,urls.allSatisfy({ $0.isFileURL }) else {
            if let surface=surface() { terminalInputFeedback(L("一次最多发送 64 项（包含文件夹及子项）"),in:surface) }; return false
        }
        let next=submit(urls,session)
        guard next != 0 else { terminalInputFeedback(L("文件发送已被只读或剪贴板设置阻止"),in:surface); return false }
        timeout?.invalidate();self.session=session;id=next;state = .preparing;count=urls.count
        receiving=false;receiveCancel=nil
        names=urls.map(\.lastPathComponent).joined(separator:"\n");done=0;total=0;error="";cancelRequested=false;timedOut=false
        pasteboardVersion=NSPasteboard.general.changeCount;install();refresh()
        let timer=Timer(timeInterval:15,repeats:false) { [weak self,weak session] _ in
            guard let self,self.id == next,self.state == .preparing else { return }
            if let session { self.cancelTransfer(next,session) };self.timeout=nil;self.timedOut=true;self.state = .failed
            self.error=L("远端尚未确认文件剪贴板能力，请重新连接后重试");self.refresh()
        }
        timeout=timer;RunLoop.main.add(timer,forMode:.common);return true
    }
    func receive(_ event:hb_rd_event,from source:RdSession) {
        if receiving { receiveDownload(event,from:source);return }
        guard session === source,event.type == HB_RD_EV_FILE_CLIPBOARD,event.id == id,!timedOut else { return }
        let code=event.code
        if cancelRequested && ![Int32(HB_RD_FILE_CANCELLED.rawValue),Int32(HB_RD_FILE_FAILED.rawValue)].contains(code) { return }
        if [Int32(HB_RD_FILE_OFFERED.rawValue),Int32(HB_RD_FILE_PROGRESS.rawValue),Int32(HB_RD_FILE_SENT.rawValue)].contains(code) { done=event.done;total=event.total }
        switch code {
        case Int32(HB_RD_FILE_OFFERED.rawValue):state = .waiting
        case Int32(HB_RD_FILE_PROGRESS.rawValue):state = .providing
        case Int32(HB_RD_FILE_SENT.rawValue):state = .provided
        case Int32(HB_RD_FILE_CANCELLED.rawValue):state = .cancelled
        case Int32(HB_RD_FILE_FAILED.rawValue):
            state=cancelRequested ? .cancelled : .failed
            switch event.text.str {
            case "unsupported":error=L("远端尚未提供文件剪贴板能力")
            case "source_changed":error=L("源文件或文件夹已变化或不可读取，请重新拖入")
            case "invalid_files":error=L("请选择可读的文件或文件夹；总计最多 64 项、16 层，名称须适用于 Windows，且不能包含链接。")
            case "policy":error=L("文件发送已被只读或剪贴板设置阻止")
            default:error=L("无法准备文件，请稍后重试")
            }
        default:return
        }
        timeout?.invalidate();timeout=nil
        if pill == nil { install() };refresh()
    }
    func showReceive(id:UInt64,name:String,total:UInt64,session:RdSession,cancel:@escaping (UInt64,RdSession)->Void) {
        timeout?.invalidate();timeout=nil;self.session=session;self.id=id;receiving=true;receiveCancel=cancel
        state = .providing;names=name;self.total=total;done=0;error="";cancelRequested=false;timedOut=false;install();refresh()
    }
    private func receiveDownload(_ event:hb_rd_event,from source:RdSession) {
        guard session === source,event.type==HB_RD_EV_FILE_RECEIVE,event.id==id else { return }
        done=event.done;total=event.total
        switch event.code {
        case Int32(HB_RD_RECEIVE_STARTED.rawValue),Int32(HB_RD_RECEIVE_PROGRESS.rawValue):
            if !cancelRequested { state = .providing }
        case Int32(HB_RD_RECEIVE_COMPLETE.rawValue):state = .provided
        case Int32(HB_RD_RECEIVE_CANCELLED.rawValue):state = .cancelled
        case Int32(HB_RD_RECEIVE_FAILED.rawValue):
            state = .failed
            switch event.text.str {
            case "selection_changed":error=L("远端复制内容已变化，请重新复制文件")
            case "policy":error=L("文件接收已被剪贴板设置阻止")
            case "timeout":error=L("接收文件超时，请重新复制后重试")
            case "storage":error=L("无法保存文件，请检查目标目录或同名文件")
            default:error=L("无法接收远端文件，请重新复制后重试")
            }
        default:return
        }
        refresh()
    }
    func cancel() {
        guard let id,state != .cancelling,state != .cancelled,state != .failed else { return }
        cancelRequested=true;state = .cancelling;if let session { (receiving ? receiveCancel : cancelTransfer)?(id,session) };refresh()
    }
    private func install() {
        pill?.removeFromSuperview();guard let surface=surface() else { return }
        let label=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text")
        label.setAccessibilityIdentifier("rdp-files-status");label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let button=HBtn(L("取消"),style:.gray,sm:true);button.setAccessibilityIdentifier("rdp-files-cancel")
        button.onTap={ [weak self] in guard let self else { return };if self.finished { self.removePill() } else { self.cancel() } }
        let row=NSStackView(views:[label,button]);row.spacing=8
        let progress=TransferProgressView(frame:.zero),stack=NSStackView(views:[row,progress]);stack.orientation = .vertical;stack.alignment = .leading;stack.spacing=6
        row.translatesAutoresizingMaskIntoConstraints=false;progress.translatesAutoresizingMaskIntoConstraints=false
        stack.edgeInsets = .init(top:10,left:12,bottom:10,right:12);stack.wantsLayer=true;stack.layer?.hbBg="subtle";stack.layer?.cornerRadius=10
        stack.setAccessibilityIdentifier("rdp-files-progress");stack.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:12),stack.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-12),stack.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-12),
            row.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-24),progress.widthAnchor.constraint(equalTo:row.widthAnchor),progress.heightAnchor.constraint(equalToConstant:4)])
        pill=stack;self.label=label;self.progress=progress;self.button=button
    }
    private func refresh() {
        let status:String,color:String
        switch state {
        case .preparing:status=String(format:L("正在准备 %d 个项目…"),count);color="blue"
        case .waiting:status=L("文件已放入远端剪贴板 · 在远端文件夹按 Ctrl+V 粘贴");color="blue"
        case .providing:
            status=String(format:receiving ? L("正在接收文件 · %@ / %@") : L("正在传输文件 · %@ / %@"),ByteCountFormatter.string(fromByteCount:Int64(clamping:done),countStyle:.file),ByteCountFormatter.string(fromByteCount:Int64(clamping:total),countStyle:.file));color="blue"
        case .provided:status=receiving ? L("文件已接收到本地") : L("文件内容已发送，落盘结果请在远端确认");color="green"
        case .cancelling:status=L("正在取消文件传输…");color="cancelled"
        case .cancelled:status=L("文件传输已取消");color="cancelled"
        case .failed:status=error;color="red"
        }
        label?.stringValue=status;label?.toolTip=names;button?.titleText=finished ? L("关闭") : L("取消");button?.isEnabled=state != .cancelling
        progress?.update(percent:state == .provided ? 100 : total>0 ? min(100,Double(done)/Double(total)*100) : 0,color:color)
    }
    private func removePill() { pill?.removeFromSuperview();pill=nil;label=nil;progress=nil;button=nil }
    func invalidate() {
        timeout?.invalidate();timeout=nil
        if let id,let session { (receiving ? receiveCancel : cancelTransfer)?(id,session) };session=nil;id=nil;receiveCancel=nil;receiving=false;pasteboardVersion=nil;removePill()
    }
}
