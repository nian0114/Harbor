import AppKit
import HarborKit

final class AgentArgumentsEditor {
    private var fields:[NSTextField]=[]
    private let stack=VFlippedStack()
    private func append(_ value:String) {
        let field=NSTextField(string:value); field.setAccessibilityIdentifier("agent-argument")
        let remove=HBtn("×",style:.gray),row=NSStackView(views:[formField(field),remove]); row.spacing=8
        remove.translatesAutoresizingMaskIntoConstraints=false; remove.widthAnchor.constraint(equalToConstant:24).isActive=true; remove.heightAnchor.constraint(equalToConstant:24).isActive=true
        remove.onTap={ [weak self,weak row] in
            self?.fields.removeAll { $0 === field }; if let row { self?.stack.removeArrangedSubview(row); row.removeFromSuperview() }; field.stringValue=""
        }
        fields.append(field); stack.addArrangedSubview(row); row.translatesAutoresizingMaskIntoConstraints=false; row.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive=true
    }
    static func present(_ arguments:[String],in window:MainWindow,save:@escaping ([String])throws->Void) {
        let editor=AgentArgumentsEditor(),modal=HModal(title:L("启动参数"),width:540)
        modal.addBody(vWrappedLabel(L("每项参数单独填写，空格会保留在该项中。敏感值请通过环境变量传入。"),font:.systemFont(ofSize:12),token:"text2"))
        editor.stack.orientation = .vertical; editor.stack.alignment = .leading; editor.stack.spacing=8
        let scroll=NSScrollView(); scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.scrollerStyle = .overlay; scroll.verticalScroller=CollaborationScroller()
        editor.stack.translatesAutoresizingMaskIntoConstraints=false; scroll.documentView=editor.stack; editor.stack.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive=true
        scroll.heightAnchor.constraint(equalToConstant:240).isActive=true; modal.addBody(scroll)
        arguments.forEach { editor.append($0) }
        let add=HBtn(L("添加参数"),style:.gray); add.onTap={ editor.append("") }; add.setAccessibilityIdentifier("agent-argument-add"); modal.addBody(add)
        add.heightAnchor.constraint(equalToConstant:30).isActive=true
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
        modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("保存"),style:.primary,accept:true)
        modal.permitsDismissal={ accepted in
            guard accepted else { return true }
            do { try save(editor.fields.map(\.stringValue)); return true }
            catch { errorLabel.stringValue=error.agentLaunchMessage; return false }
        }
        modal.present(kind:"agent-arguments",in:window) { _ in editor.fields.forEach { $0.stringValue="" } }
    }
}
