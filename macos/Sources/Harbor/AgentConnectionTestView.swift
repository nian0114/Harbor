import AppKit
import HarborKit

final class AgentConnectionTestView {
    typealias Prepared=(request:AgentConnectionRequest,current:()->Bool)
    let view=VFlippedStack()
    private let test=HBtn(L("测试连接"),style:.gray),use=HBtn(L("添加返回的模型候选"),style:.gray)
    private let status=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2")
    private let prepare:()throws->Prepared,onImport:(([AgentConnectionProfile.Model])->Void)?
    private var probe:AgentConnectionProbe?,revision=UUID(),models:[AgentConnectionProfile.Model]=[],current:(()->Bool)?
    init(prepare:@escaping ()throws->Prepared,onImport:(([AgentConnectionProfile.Model])->Void)?=nil,onResize:@escaping ()->Void) {
        self.prepare=prepare;self.onImport=onImport
        view.orientation = .vertical;view.alignment = .leading;view.spacing=8
        test.setAccessibilityIdentifier("agent-connection-test");use.setAccessibilityIdentifier("agent-connection-import");status.setAccessibilityIdentifier("agent-connection-result")
        use.isEnabled=false;use.isHidden=onImport==nil
        for button in [test,use] { button.translatesAutoresizingMaskIntoConstraints=false;button.heightAnchor.constraint(equalToConstant:30).isActive=true }
        view.addArrangedSubview(vWrappedLabel(L("只测试模型列表接口与 API 凭据，不发起对话；CLI 登录状态需另行验证。"),font:.systemFont(ofSize:12),token:"text2"))
        view.addArrangedSubview(NSStackView(views:[test,use]));view.addArrangedSubview(status)
        status.translatesAutoresizingMaskIntoConstraints=false;status.widthAnchor.constraint(equalTo:view.widthAnchor).isActive=true
        test.onTap={ [weak self] in
            guard let self else { return };self.cancel();let token=UUID();self.revision=token
            self.models=[];self.current=nil;self.use.isEnabled=false
            do {
                let prepared=try self.prepare();self.test.isEnabled=false;self.status.hbText="text2";self.status.stringValue=L("正在读取模型列表…");onResize()
                self.probe=AgentConnectionProbe.start(prepared.request) { [weak self] result in
                    guard let self,self.revision==token else { return };self.probe=nil;self.test.isEnabled=true
                    guard prepared.current() else { self.status.hbText="red";self.status.stringValue=L("配置已变化，请重新测试");onResize();return }
                    switch result {
                    case .success(let catalog):
                        self.models=catalog.models;self.current=prepared.current;self.use.isEnabled = !catalog.models.isEmpty
                        self.status.hbText="green"
                        self.status.stringValue=String(format:L("已读取 %d 个模型；尚未测试对话或 CLI 登录。"),catalog.models.count)
                        if !catalog.usedCredential { self.status.stringValue += "\n"+L("本机接口未使用 API 凭据。") }
                        if catalog.limited { self.status.stringValue += "\n"+L("只读取了一页模型，其他模型可手动添加。") }
                    case .failure(let error):self.status.hbText="red";self.status.stringValue=Self.message(error)
                    }
                    onResize()
                }
            }catch {
                self.test.isEnabled=true;self.status.hbText="red"
                if let failure=error as? AgentConnectionFailure { self.status.stringValue=Self.message(failure) }
                else if let error=error as? AgentLaunchError,error == .missingCredential { self.status.stringValue=error.agentLaunchMessage }
                else if case CollaborationError.modelConflict=error { self.status.stringValue=error.agentLaunchMessage }
                else { self.status.stringValue=L("连接配置无效，请检查环境变量与凭据引用") }
                onResize()
            }
        }
        use.onTap={ [weak self] in
            guard let self,self.current?()==true else { self?.use.isEnabled=false;self?.status.stringValue=L("配置已变化，请重新测试");onResize();return }
            self.onImport?(self.models);self.use.isEnabled=false;onResize()
        }
    }
    deinit { cancel() }
    func cancel() { revision=UUID();probe?.cancel();probe=nil;models=[];current=nil;use.isEnabled=false;test.isEnabled=true }
    private static func message(_ error:AgentConnectionFailure)->String {
        switch error {
        case .unsupportedTool:return L("此工具尚未适配模型列表测试，请在 CLI 中验证连接")
        case .remoteRequiresSSH:return L("远端成员需要在其 SSH 环境中测试，不能用本机连接代替")
        case .invalidEndpoint:return L("API 地址无效；请使用 HTTPS 或本机 HTTP，且不要在地址中放入凭据")
        case .missingCredential:return L("未配置可测试的 API 凭据；CLI 登录配置需在 CLI 中验证")
        case .invalidCredential:return L("API 凭据格式无效")
        case .authentication:return L("API 认证失败，请检查凭据")
        case .permission:return L("API 拒绝访问模型列表，请检查权限")
        case .quota:return L("API 返回额度或余额不足")
        case .rateLimited(let until):
            if let until { return String(format:L("API 请求被限流，约 %d 秒后可重试"),max(0,Int(ceil(until.timeIntervalSinceNow)))) }
            return L("API 请求被限流，服务端未提供恢复时间")
        case .unsupportedCatalog:return L("服务端未提供此模型列表接口；这不代表对话模型不可用")
        case .http(let code):return String(format:L("API 返回 HTTP %d"),code)
        case .network:return L("无法连接 API，请检查网络与地址")
        case .timeout:return L("API 连接测试超时")
        case .tls:return L("API TLS 验证失败，请检查证书与地址")
        case .cancelled:return L("连接测试已取消")
        case .tooLarge:return L("模型列表响应过大，已停止读取")
        case .invalidResponse:return L("模型列表响应格式无效")
        }
    }
}
