import AppKit
import CHarbor
import HarborKit

/// One explicit additional launch at a time, bound to the owning connection.
/// A missing receipt holds its request ID; it is never silently retried.
final class RemoteAppLauncher {
    var favorites: RemoteAppFavorites?
    weak var session: RdSession?
    var catalogAllowed: () -> Bool = { false }
    weak var windows: RemoteAppWindows?
    private let isCurrent: () -> Bool
    private let available: () -> Bool
    private let send: (RemoteAppLaunchRequest) -> UInt64
    private var invalidated = false
    private(set) var pendingID: UInt64?
    private(set) var deniedProgram: String?
    private var pendingProgram: String?
    private(set) var status: String?
    private(set) var modal: HModal?
    var onChange: (() -> Void)?
    var onPolicy: (() -> Void)?
    var canLaunch: Bool { !invalidated && pendingID == nil && isCurrent() && available() }
    init(isCurrent: @escaping () -> Bool, available: @escaping () -> Bool, send: @escaping (RemoteAppLaunchRequest) -> UInt64) {
        self.isCurrent = isCurrent; self.available = available; self.send = send
    }
    func present(in window: NSWindow?) {
        guard canLaunch, modal == nil else { return }
        let sheet = HModal(title:L("打开远端应用"),width:560)
        sheet.addBody(vWrappedLabel(L("在当前连接中启动另一个应用，已打开的窗口保持运行。"),font:.systemFont(ofSize:12),token:"text2"))
        let program = NSTextField(), arguments = NSTextField(), directory = NSTextField()
        program.setAccessibilityIdentifier("remote-app-add-program"); arguments.setAccessibilityIdentifier("remote-app-add-arguments"); directory.setAccessibilityIdentifier("remote-app-add-directory")
        let error = vWrappedLabel("",font:.systemFont(ofSize:12),token:"red")
        let picker = favorites.map { RemoteAppFavoritesMenu($0,sheet:sheet,program:program,arguments:arguments,directory:directory,error:error,windows:windows,session:session) }
        if let picker {
            picker.catalogAllowed = { [weak self,weak sheet] in
                guard let self, let sheet, self.modal === sheet else { return false }
                return self.canLaunch && self.catalogAllowed()
            }
            sheet.addBody(picker)
        }
        sheet.addBody(formLabeledGroup(L("远端应用（必填）"),input:formField(program)))
        sheet.addBody(formLabeledGroup(L("启动参数（可选）"),input:formField(arguments)))
        sheet.addBody(formLabeledGroup(L("工作目录（可选）"),input:formField(directory)))
        sheet.addBody(error)
        sheet.addFootBtn(L("取消"),accept:false)
        sheet.addFootBtn(L("启动应用"),style:.primary,accept:true,id:"remote-app-add-launch")
        sheet.permitsDismissal = { [weak self,weak sheet] accepted in
            guard accepted else { return true }
            guard let self, let request = RemoteAppLaunchRequest(program:program.stringValue,arguments:arguments.stringValue,directory:directory.stringValue) else {
                error.stringValue = L("请填写应用；路径或目录最多 4096 字节，参数最多 8192 字节，不能包含控制字符。")
                sheet?.refitToContent(); return false
            }
            guard self.canLaunch else {
                error.stringValue = L("当前会话尚未就绪或正在等待启动回执，请稍后重试。")
                sheet?.refitToContent(); return false
            }
            guard picker?.validateSelection(request.program) != false else { return false }
            let id = self.send(request)
            guard id != 0 else {
                error.stringValue = L("当前会话尚未就绪或正在等待启动回执，请稍后重试。")
                sheet?.refitToContent(); return false
            }
            self.pendingProgram = request.program
            self.deniedProgram = nil
            self.pendingID = id; self.status = L("正在等待新应用的启动回执…"); self.onChange?()
            return true
        }
        modal = sheet
        sheet.present(kind:"remote-app-add",in:window) { [weak self] _ in self?.modal = nil; self?.onChange?() }
        program.selectText(nil)
    }
    func receive(_ event: hb_rd_event) {
        guard !invalidated, isCurrent(), event.type == HB_RD_EV_RAIL, event.id != 0, event.id == pendingID else { return }
        defer { if pendingID == nil { pendingProgram = nil } }
        switch event.code {
        case Int32(HB_RD_RAIL_APP_STARTED.rawValue):
            pendingID = nil; status = L("服务端已接受新应用启动；窗口由远端继续更新。")
        case Int32(HB_RD_RAIL_EXEC_FAILED.rawValue):
            let key = event.text.str
            if key == "execute_response_timeout" || key == "execute_send_failed" {
                status = L("新应用启动结果未知；为避免重复启动，将等待回执。也可手动重新连接。")
            } else {
                pendingID = nil
                switch key {
                case "not_in_allowlist": status = L("应用不在远端 RAIL 白名单中，请查看白名单引导。")
                case "file_not_found": status = L("远端找不到应用，请检查应用路径或发布别名。")
                case "session_locked": status = L("远端会话已锁定，请先恢复可操作桌面。")
                case "view_only": status = L("只读切换已撤销新应用启动请求。")
                case "request_revoked": status = L("新应用启动请求已撤销；已打开的窗口保持运行。")
                default: status = L("新应用未能启动；已打开的窗口保持运行。")
                }
                if key == "not_in_allowlist" { deniedProgram = pendingProgram; onPolicy?() }
            }
        default: return
        }
        onChange?()
    }
    func invalidate() {
        invalidated = true; modal?.dismiss(false); modal = nil
        pendingProgram = nil; deniedProgram = nil
        pendingID = nil; status = nil; onChange = nil; onPolicy = nil
    }
}
