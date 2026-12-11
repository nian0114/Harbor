import AppKit
import HarborKit
import CHarbor

final class AgentEnvironmentEditor:NSObject {
    struct Credential { let id:String,name:String }
    private final class Row:NSObject {
        let view=NSStackView(),key=NSTextField(),value=NSTextField(),mode=NSPopUpButton(),credential=NSPopUpButton(),enabled=NSButton(checkboxWithTitle:L("启用"),target:nil,action:nil)
        let credentials:[Credential]
        init(_ variable:AgentLaunchConfiguration.Variable,credentials:[Credential],remove:@escaping (Row)->Void) {
            self.credentials=credentials; super.init()
            key.stringValue=variable.key; key.setAccessibilityIdentifier("agent-env-key")
            value.stringValue=variable.value ?? ""; value.setAccessibilityIdentifier("agent-env-value")
            mode.addItems(withTitles:[L("普通值"),L("保险库凭据"),L("移除继承变量")]); mode.selectItem(at:variable.removed ? 2 : variable.secretID == nil ? 0 : 1)
            mode.target=self; mode.action=#selector(changed); mode.setAccessibilityIdentifier("agent-env-mode")
            credential.addItems(withTitles:[L("选择凭据")]+credentials.map(\.name)); credential.setAccessibilityIdentifier("agent-env-credential")
            if let id=variable.secretID,let index=credentials.firstIndex(where:{ $0.id == id }) { credential.selectItem(at:index+1) }
            enabled.state=variable.enabled ? .on : .off; enabled.setAccessibilityIdentifier("agent-env-enabled")
            let removeButton=HBtn("×",style:.gray); removeButton.onTap={ [weak self] in if let self { remove(self) } }; removeButton.setAccessibilityIdentifier("agent-env-remove")
            removeButton.translatesAutoresizingMaskIntoConstraints=false; removeButton.widthAnchor.constraint(equalToConstant:24).isActive=true; removeButton.heightAnchor.constraint(equalToConstant:24).isActive=true
            let line=NSStackView(views:[enabled,formField(key,placeholder:"VARIABLE_NAME"),mode,removeButton]); line.spacing=8
            view.orientation = .vertical; view.alignment = .leading; view.spacing=6
            let plain=formField(value),secret=formField(credential)
            view.addArrangedSubview(line); view.addArrangedSubview(plain); view.addArrangedSubview(secret)
            for child in [line,plain,secret] { child.translatesAutoresizingMaskIntoConstraints=false; child.widthAnchor.constraint(equalTo:view.widthAnchor).isActive=true }
            changed()
        }
        @objc private func changed() {
            view.arrangedSubviews[1].isHidden=mode.indexOfSelectedItem != 0
            view.arrangedSubviews[2].isHidden=mode.indexOfSelectedItem != 1
            if mode.indexOfSelectedItem != 0 { value.stringValue="" }
        }
        func variable() throws -> AgentLaunchConfiguration.Variable {
            switch mode.indexOfSelectedItem {
            case 1:
                guard credentials.indices.contains(credential.indexOfSelectedItem-1) else { throw AgentLaunchError.missingCredential }
                return .init(key:key.stringValue,secretID:credentials[credential.indexOfSelectedItem-1].id,enabled:enabled.state == .on)
            case 2:return .init(key:key.stringValue,removed:true,enabled:enabled.state == .on)
            default:return .init(key:key.stringValue,value:value.stringValue,enabled:enabled.state == .on)
            }
        }
    }
    let view=NSStackView()
    private let credentials:[Credential],list=VFlippedStack()
    private var rows:[Row]=[]
    private var listHeight:NSLayoutConstraint!
    var onResize:(()->Void)?
    init(variables:[AgentLaunchConfiguration.Variable],credentials:[Credential]) {
        self.credentials=credentials; super.init()
        view.orientation = .vertical; view.alignment = .leading; view.spacing=12
        list.orientation = .vertical; list.alignment = .leading; list.spacing=14
        view.addArrangedSubview(vWrappedLabel(L("仅作用于下次启动的成员进程；敏感变量请选择保险库凭据。"),font:.systemFont(ofSize:12),token:"text2"))
        let scroll=NSScrollView(); scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.scrollerStyle = .overlay; scroll.verticalScroller=CollaborationScroller()
        list.translatesAutoresizingMaskIntoConstraints=false; scroll.documentView=list; list.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive=true
        listHeight=scroll.heightAnchor.constraint(equalToConstant:0); listHeight.isActive=true; view.addArrangedSubview(scroll)
        let add=HBtn(L("添加变量"),style:.gray); add.setAccessibilityIdentifier("agent-env-add"); add.onTap={ [weak self] in self?.add(.init(key:"")) }; view.addArrangedSubview(add)
        add.heightAnchor.constraint(equalToConstant:30).isActive=true
        for child in view.arrangedSubviews { child.translatesAutoresizingMaskIntoConstraints=false; child.widthAnchor.constraint(equalTo:view.widthAnchor).isActive=true }
        variables.forEach { self.add($0) }
    }
    private func add(_ variable:AgentLaunchConfiguration.Variable) {
        let row=Row(variable,credentials:credentials) { [weak self] row in
            self?.rows.removeAll { $0 === row }; self?.list.removeArrangedSubview(row.view); row.view.removeFromSuperview(); row.value.stringValue=""
            self?.resize()
        }
        rows.append(row); list.addArrangedSubview(row.view); row.view.translatesAutoresizingMaskIntoConstraints=false; row.view.widthAnchor.constraint(equalTo:list.widthAnchor).isActive=true
        resize()
    }
    private func resize() { listHeight.constant=CGFloat(min(280,rows.count*100)); if view.window != nil { onResize?() } }
    func variables() throws -> [AgentLaunchConfiguration.Variable] {
        let values=try rows.map { try $0.variable() }; var configuration=AgentLaunchConfiguration(); configuration.variables=values; try configuration.validate(); return values
    }
    func clear() { rows.forEach { $0.value.stringValue="" } }
    static func vaultCredentials() -> [Credential] {
        let objects=Vault.shared.list("cred"); defer { objects.forEach { hb_obj_free($0) } }
        return objects.filter { !hb_obj_tombstone($0) }.map { Credential(id:hb_obj_id($0).str,name:hb_obj_get_str($0,"name").str) }
    }
    static func present(_ initial:[AgentLaunchConfiguration.Variable],in window:MainWindow,save:@escaping ([AgentLaunchConfiguration.Variable])throws->Void) {
        let editor=AgentEnvironmentEditor(variables:initial,credentials:vaultCredentials()),modal=HModal(title:L("成员环境变量"),width:600)
        editor.onResize={ [weak modal] in modal?.refitToContent() }
        modal.addBody(editor.view)
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
        modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("保存"),style:.primary,accept:true)
        modal.permitsDismissal={ accepted in
            guard accepted else { return true }
            do { try save(editor.variables()); return true }
            catch { errorLabel.stringValue=L("无法保存：请检查变量名、重复项，并使用保险库保存敏感值。"); return false }
        }
        modal.present(kind:"agent-environment",in:window) { _ in editor.clear() }
    }
}
