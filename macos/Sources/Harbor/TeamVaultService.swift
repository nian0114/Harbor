import AppKit
import CHarbor
import HarborKit

struct TeamVaultSummary {
    let accessID:String
    let info:[String:Any]
    var team:String { info["team"] as? String ?? "" }
    var name:String { info["name"] as? String ?? team }
    var status:String { info["status"] as? String ?? "" }
    var role:String { info["role"] as? String ?? "viewer" }
    var owner:Bool { role == "owner" }
    var editable:Bool { status == "active" && role != "viewer" }
    var items:[[String:Any]] { info["items"] as? [[String:Any]] ?? [] }
    var members:[[String:Any]] { info["members"] as? [[String:Any]] ?? [] }
}

/// Owns only account-bound encrypted snapshots. HTTP uses SyncService's TLS,
/// bearer-generation and device-revocation handling; it never sends a DEK/VK.
final class TeamVaultService {
    static let shared=TeamVaultService()
    static let changed=Notification.Name("harbor-team-vault-changed")
    private(set) var entries:[TeamVaultSummary]=[]
    private(set) var busy=Set<String>()
    private(set) var errors:[String:String]=[:]
    private var timer:Timer?,debounce:DispatchWorkItem?
    private var observers:[NSObjectProtocol]=[]
    private var lastContext=""
    private let sync=SyncService.shared
    var signedIn:Bool { context != nil }
    private var context:(String,String)? {
        guard let core=sync.sync,sync.state != .signedOut,let server=sync.server else { return nil }
        var account:UnsafeMutablePointer<CChar>?
        guard hb_sync_get_account(core,&account,nil,nil,nil)==HB_OK,let account else { return nil }
        defer { free(account) };return (server,String(cString:account))
    }
    private init() {
        observers.append(NotificationCenter.default.addObserver(forName:.hbSyncChanged,object:nil,queue:.main) { [weak self] _ in self?.accountChanged() })
        observers.append(NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            guard let self,let type=note.userInfo?["type"] as? String,type == "team_access" || type == "reset" else { return }
            self.reload()
        })
        timer=Timer.scheduledTimer(withTimeInterval:30,repeats:true) { [weak self] _ in self?.refreshAll() }
        reload();DispatchQueue.main.async { [weak self] in self?.accountChanged() }
    }
    private func emit() { NotificationCenter.default.post(name:Self.changed,object:self) }
    private func accountChanged() {
        let value=context.map { $0.0+"\n"+$0.1 } ?? ""
        if value != lastContext {
            lastContext=value;errors=[:];reload()
            // Cached team keys disappear immediately after sign out/change.
            NotificationCenter.default.post(name:.hbVaultChanged,object:self,userInfo:["type":"team_access"])
        }
        debounce?.cancel();let work=DispatchWorkItem { [weak self] in self?.refreshAll() }
        debounce=work;DispatchQueue.main.asyncAfter(deadline:.now()+1,execute:work)
    }
    func reload() {
        entries=Vault.shared.list("team_access").compactMap { object in
            defer { hb_obj_free(object) };let id=hb_obj_id(object).str
            guard let vault=Vault.shared.vault,let state=hb_team_load(vault,id) else { return nil }
            defer { hb_secret_free(state) };var output:UnsafeMutablePointer<CChar>?
            guard hb_team_info(state,&output)==HB_OK,let output else { return nil }
            defer { free(output) }
            guard let info=(try? JSONSerialization.jsonObject(with:Data(String(cString:output).utf8))) as? [String:Any] else { return nil }
            return TeamVaultSummary(accessID:id,info:info)
        }
        emit()
    }
    private func withKey<T>(_ body:(UnsafeMutablePointer<UInt8>)->T)->T? {
        let key=UnsafeMutablePointer<UInt8>.allocate(capacity:32)
        defer { _=memset_s(key,32,0,32);key.deallocate() }
        guard context != nil,sync.vkCopy(key) else { return nil };return body(key)
    }
    private func state(_ id:String)->UnsafeMutablePointer<CChar>? {
        guard let vault=Vault.shared.vault else { return nil };return hb_team_load(vault,id)
    }
    private func store(_ state:UnsafePointer<CChar>)->String? {
        guard let vault=Vault.shared.vault else { return nil };var id:UnsafeMutablePointer<CChar>?
        guard hb_team_store(vault,state,&id)==HB_OK,let id else { return nil };defer { free(id) };return String(cString:id)
    }
    func create(name:String,completion:@escaping (String?)->Void) {
        guard let (server,account)=context else { completion(L("请先登录 Harbor 账号"));return }
        var output:UnsafeMutablePointer<CChar>?,body:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_create(server,account,$0,name,&output,&body) }
        defer { hb_secret_free(output);free(body) }
        guard result==HB_OK,let output,let body,let id=store(output) else { completion(L("无法创建团队凭据库"));return }
        reload();send(id,method:"POST",path:"/v1/teams",body:String(cString:body),completion:completion)
    }
    func join(code:String)->(String?,String?) {
        guard let (server,account)=context else { return (nil,L("请先登录 Harbor 账号")) }
        var output:UnsafeMutablePointer<CChar>?,request:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_join(server,account,$0,code,&output,&request) }
        defer { hb_secret_free(output);free(request) }
        guard result==HB_OK,let output,let request else { return (nil,L("加入码无效或属于另一台同步服务器")) }
        // Reopening the same invitation must not replace a newer local snapshot.
        guard store(output) != nil else { return (nil,L("此团队库已存在或记录无法保存，请从已有团队库刷新")) }
        reload();return (String(cString:request),nil)
    }
    func invite(_ id:String)->String? {
        guard let state=state(id) else { return nil };defer { hb_secret_free(state) }
        var output:UnsafeMutablePointer<CChar>?;guard hb_team_invite(state,&output)==HB_OK,let output else { return nil };defer { free(output) };return String(cString:output)
    }
    func requestCode(_ id:String)->String? {
        guard let state=state(id) else { return nil };defer { hb_secret_free(state) }
        var output:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_request_code(state,$0,&output) };defer { free(output) }
        return result==HB_OK ? output.map { String(cString:$0) } : nil
    }
    func refreshAll() { for entry in entries { refresh(entry.accessID) } }
    func refresh(_ id:String,completion:((String?)->Void)?=nil) {
        guard !busy.contains(id),let entry=entries.first(where: { $0.accessID==id }),context != nil else { completion?(L("团队库当前不可用或正在处理"));return }
        busy.insert(id);emit()
        sync.teamRequest("GET","/v1/teams/"+entry.team) { [weak self] status,body in
            guard let self else { return };self.busy.remove(id)
            var error:String?
            if status==200,let body { error=self.accept(id,packet:body) }
            else if status==403,entry.status == "active" || entry.status == "stale" {
                error=self.denyAccess(id)
            } else if status==403,entry.status == "waiting" { error=nil }
            else if status==403,entry.status == "pending" { error=L("团队库尚未确认创建，可重试发布") }
            else { error=L("团队库刷新失败，保留上次已验证的内容") }
            self.errors[id]=error;self.reload();completion?(error)
        }
    }
    private func denyAccess(_ id:String)->String {
        var saved=false
        if let vault=Vault.shared.vault { hb_team_suspend(vault,id) }
        if let state=state(id) {
            defer { hb_secret_free(state) };var revoked:UnsafeMutablePointer<CChar>?
            if hb_team_revoke_local(state,&revoked)==HB_OK,let revoked {
                defer { hb_secret_free(revoked) };saved=store(revoked) != nil
            }
        }
        NotificationCenter.default.post(name:.hbVaultChanged,object:self,userInfo:["type":"team_access"])
        return saved ? L("团队访问已撤销，已移除本机可用凭据") : L("团队访问已撤销，本次运行已阻止凭据使用，但缓存清理失败，请退出账号后重试")
    }
    private func accept(_ id:String,packet:String)->String? {
        guard let state=state(id) else { return L("账号已变化或团队记录不可用") };defer { hb_secret_free(state) }
        var updated:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_apply(state,$0,packet,&updated) };defer { hb_secret_free(updated) }
        guard result==HB_OK,let updated else { return L("团队签名、成员身份或版本校验失败，未替换现有凭据") }
        if strcmp(state,updated) != 0,store(updated)==nil { return L("团队凭据本地保存失败") }
        return nil
    }
    private func send(_ id:String,method:String,path:String,body:String,completion:@escaping (String?)->Void) {
        guard !busy.contains(id) else { completion(L("团队库正在处理，请稍后重试"));return }
        busy.insert(id);emit()
        sync.teamRequest(method,path,body) { [weak self] status,response in
            guard let self else { return };self.busy.remove(id)
            let error:String?
            if (status==200 || status==201),let response { error=self.accept(id,packet:response) }
            else if status==409 { error=L("团队内容已被其他设备修改，请刷新后重新操作") }
            else if status==403,let response,
                    let data=response.data(using:.utf8),let reply=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                    reply["error"] as? String == "team_access_denied" { error=self.denyAccess(id) }
            else if status==403 { error=L("没有团队编辑权限或访问已被撤销") }
            else { error=L("团队提交失败，未更改本地已确认的内容") }
            self.errors[id]=error;self.reload();completion(error)
        }
    }
    func change(_ id:String,operation:[String:Any],completion:@escaping (String?)->Void) {
        guard !busy.contains(id),let entry=entries.first(where: { $0.accessID==id }),let state=state(id) else { completion(L("团队库当前不可用或正在处理"));return }
        defer { hb_secret_free(state) }
        guard let data=try? JSONSerialization.data(withJSONObject:operation),let json=String(data:data,encoding:.utf8) else { completion(L("团队修改内容无效"));return }
        var output:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_prepare(state,$0,json,&output) };defer { free(output) }
        guard result==HB_OK,let output else { completion(L("无法准备团队修改，请检查权限和输入内容"));return }
        send(id,method:"PUT",path:"/v1/teams/"+entry.team,body:String(cString:output),completion:completion)
    }
    func publish(_ id:String,credentialID:String,completion:@escaping (String?)->Void) {
        guard !busy.contains(id),let vault=Vault.shared.vault,let entry=entries.first(where: { $0.accessID==id }),let state=state(id) else { completion(L("团队库当前不可用或正在处理"));return }
        defer { hb_secret_free(state) };var output:UnsafeMutablePointer<CChar>?
        let result=withKey { hb_team_prepare_credential(vault,state,$0,credentialID,&output) };defer { free(output) }
        guard result==HB_OK,let output else { completion(L("无法共享此凭据；仅支持已保存在库中的密码和软件 SSH 私钥"));return }
        send(id,method:"PUT",path:"/v1/teams/"+entry.team,body:String(cString:output),completion:completion)
    }
    func delete(_ id:String,completion:@escaping (String?)->Void) {
        guard !busy.contains(id),let entry=entries.first(where: { $0.accessID==id }),entry.owner else { completion(L("只有管理员可以删除团队库"));return }
        busy.insert(id);emit()
        sync.teamRequest("DELETE","/v1/teams/"+entry.team) { [weak self] status,_ in
            guard let self else { return };self.busy.remove(id)
            guard status==200,let vault=Vault.shared.vault,let state=self.state(id) else { completion(L("团队库删除失败，请刷新后重试"));self.emit();return }
            defer { hb_secret_free(state) };hb_team_suspend(vault,id);var revoked:UnsafeMutablePointer<CChar>?
            let result=hb_team_revoke_local(state,&revoked);defer { hb_secret_free(revoked) }
            let saved=result==HB_OK && revoked.map { self.store($0) != nil } == true
            NotificationCenter.default.post(name:.hbVaultChanged,object:self,userInfo:["type":"team_access"])
            self.reload();completion(saved ? nil : L("团队库已删除，本机记录清理失败；本次运行已阻止使用"))
        }
    }
    func retryCreate(_ id:String,completion:@escaping (String?)->Void) {
        guard let state=state(id) else { completion(L("团队记录不可用"));return };defer { hb_secret_free(state) }
        var output:UnsafeMutablePointer<CChar>?
        guard hb_team_pending_body(state,&output)==HB_OK,let output else { completion(L("团队记录不可用"));return };defer { free(output) }
        send(id,method:"POST",path:"/v1/teams",body:String(cString:output),completion:completion)
    }
}
