import AppKit
import HarborKit

final class AgentProfileEditor {
    private let models=VFlippedStack()
    private var modelFields:[(NSTextField,NSTextField)]=[]
    private var connectionTest:AgentConnectionTestView?
    private func model(_ candidate:AgentConnectionProfile.Model) {
        let name=NSTextField(string:candidate.name),id=NSTextField(string:candidate.id),remove=HBtn("×",style:.gray)
        name.setAccessibilityIdentifier("agent-profile-model-name"); id.setAccessibilityIdentifier("agent-profile-model-id")
        let nameBox=formField(name,placeholder:L("显示名")),idBox=formField(id,placeholder:L("实际模型 ID"))
        let row=NSStackView(views:[nameBox,idBox,remove]); row.spacing=8
        nameBox.widthAnchor.constraint(equalTo:idBox.widthAnchor).isActive=true
        remove.translatesAutoresizingMaskIntoConstraints=false; remove.widthAnchor.constraint(equalToConstant:24).isActive=true; remove.heightAnchor.constraint(equalToConstant:24).isActive=true
        remove.onTap={ [weak self,weak row] in
            self?.modelFields.removeAll { $0.0 === name }; if let row { self?.models.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        modelFields.append((name,id)); models.addArrangedSubview(row); row.translatesAutoresizingMaskIntoConstraints=false; row.widthAnchor.constraint(equalTo:models.widthAnchor).isActive=true
    }
    static func present(initial:AgentConnectionProfile?,seed:AgentConnectionProfile,in window:MainWindow,store:AgentLibraryStore,saved:@escaping (AgentConnectionProfile)->Void) {
        let editor=AgentProfileEditor(),modal=HModal(title:L("连接配置"),width:640),name=NSTextField(string:seed.name)
        name.setAccessibilityIdentifier("agent-profile-name"); modal.addBody(formLabeledGroup(L("配置名称"),input:formField(name)))
        let environment=AgentEnvironmentEditor(variables:seed.variables,credentials:AgentEnvironmentEditor.vaultCredentials()); modal.addBody(environment.view)
        environment.onResize={ [weak modal] in modal?.refitToContent() }
        modal.addBody(vWrappedLabel(L("模型候选由你维护，未经当前连接验证。留空不会限制自定义模型。"),font:.systemFont(ofSize:12),token:"text2"))
        editor.models.orientation = .vertical; editor.models.alignment = .leading; editor.models.spacing=8
        seed.models.forEach { editor.model($0) }; modal.addBody(editor.models)
        let add=HBtn(L("添加模型候选"),style:.gray); add.onTap={ [weak modal] in editor.model(.init(id:"",name:"")); modal?.refitToContent() }; add.setAccessibilityIdentifier("agent-profile-add-model"); modal.addBody(add)
        add.heightAnchor.constraint(equalToConstant:30).isActive=true
        let test=AgentConnectionTestView(prepare:{
            let variables=try environment.variables();var configuration=AgentLaunchConfiguration();configuration.variables=variables
            let request=try AgentConnectionRequest.prepare(tool:seed.tool,configuration:configuration,inherited:AgentTermTab.inheritedEnvironment,secret:AgentTermTab.credential)
            return (request,{ (try? environment.variables())==variables })
        },onImport:{ [weak editor] models in
            guard let editor else { return };var present=Set(editor.modelFields.map { $0.1.stringValue })
            for candidate in models where editor.modelFields.count<128 && present.insert(candidate.id).inserted { editor.model(candidate) }
        },onResize:{ [weak modal] in modal?.refitToContent() })
        editor.connectionTest=test;modal.addBody(test.view)
        let cooldown=NSTextField(string:seed.estimatedCooldownSeconds.map { String(Int($0)) } ?? ""); cooldown.setAccessibilityIdentifier("agent-profile-cooldown")
        modal.addBody(formLabeledGroup(L("估计冷却秒数（留空使用指数退避）"),input:formField(cooldown)))
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
        var result:AgentConnectionProfile?
        modal.addFootBtn(L("取消"),accept:false,id:"agent-profile-cancel"); modal.addFootBtn(L("保存"),style:.primary,accept:true,id:"agent-profile-save")
        modal.permitsDismissal={ [weak modal] accepted in
            guard accepted else { return true }
            do {
                let seconds:Double?
                if cooldown.stringValue.isEmpty { seconds=nil }
                else { guard let value=Double(cooldown.stringValue) else { throw CollaborationError.invalidConfiguration }; seconds=value }
                let profile=AgentConnectionProfile(id:seed.id,name:name.stringValue,tool:seed.tool,variables:try environment.variables(),models:editor.modelFields.map { .init(id:$0.1.stringValue,name:$0.0.stringValue) },estimatedCooldownSeconds:seconds)
                try profile.validate()
                try store.update { library in
                    if let initial {
                        guard let index=library.profiles.firstIndex(where:{ $0.id == initial.id }),library.profiles[index] == initial else { throw CollaborationError.invalidConfiguration }
                        library.profiles[index]=profile
                    } else { library.profiles.append(profile) }
                }
                result=profile; return true
            } catch { errorLabel.stringValue=L("无法保存连接配置，请检查字段或重新打开以读取最新版本。"); modal?.refitToContent(); return false }
        }
        modal.present(kind:"agent-profile",in:window) { accepted in editor.connectionTest?.cancel();environment.clear(); if accepted,let result { saved(result) } }
    }
}
