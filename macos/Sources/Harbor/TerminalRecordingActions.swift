import AppKit
import UniformTypeIdentifiers
import CHarbor
import HarborKit

enum TerminalRecordingActions {
    static func toggle(_ leaf:TermTab,in parent:NSWindow?) {
        guard let session=leaf.session,let pointer=session.sess else { return }
        if hb_session_recording(pointer) { hb_session_record_stop(pointer);return }
        guard session.alive,let parent,parent.attachedSheet == nil else { return }
        let alert=NSAlert();alert.messageText=L("录制终端输出？")
        alert.informativeText=L("录制保存当前画面及最多 1000 行已有历史，随后记录终端输出、窗口尺寸和时间；不会录制输入。远端回显仍可能含有密码或其他敏感内容。文件仅保存在你选择的位置，权限为仅本人读写，但未加密，也不会自动同步或备份。默认上限 1 GiB，写入失败或队列满会明确停止录制。")
        alert.addButton(withTitle:L("选择保存位置"));alert.addButton(withTitle:L("取消"))
        DialogRegistry.shared.present(alert:alert,kind:"recording-consent",in:parent,requiresExplicitAction:true,waitForDismissal:true) { [weak leaf,weak session,weak parent] accepted in
            guard accepted,let leaf,let session,leaf.session === session,session.alive,let parent else { return }
            let panel=NSSavePanel();panel.nameFieldStringValue="Harbor-"+ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")+".hbr"
            panel.allowedContentTypes=[UTType(filenameExtension:"hbr") ?? .data]
            panel.beginSheetModal(for:parent) { [weak leaf,weak session] response in
                guard response == .OK,let url=panel.url,let leaf,let session,leaf.session === session,session.alive,let pointer=session.sess else { return }
                let result=hb_session_record_start(pointer,url.path,0)
                if result != HB_OK { OperationFeedback.info(L("无法开始录制，请选择尚不存在的新文件并检查会话状态"),in:leaf.view,kind:.err) }
                leaf.refreshRecordingIndicator()
            }
        }
    }
    static func open(in window:MainWindow) {
        guard window.attachedSheet == nil else { return }
        let panel=NSOpenPanel();panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        panel.allowedContentTypes=[UTType(filenameExtension:"hbr") ?? .data]
        panel.beginSheetModal(for:window) { [weak window] response in
            guard response == .OK,let url=panel.url else { return };window?.openRecording(url)
        }
    }
}
