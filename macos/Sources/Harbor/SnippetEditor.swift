import AppKit
import HarborKit

struct SnippetDraft {
    var id: String?
    var title: String
    var body: String
    var scope: String
    var run: Bool
}

/// The modal owns this view; only a stable object ID crosses page reloads.
final class SnippetEditor: NSView {
    private let objectID: String?
    private let titleInput = NSTextField()
    private let command = SnippetBodyEditor()
    private let scopeInput = NSPopUpButton()
    private let hostInput = NSPopUpButton()
    private let groupInput = NSTextField()
    private let runInput = VSwitch(frame: .zero)
    private let error = NSTextField(wrappingLabelWithString: "")
    private let column = VFlippedStack()
    private var hostField: NSView!
    private var groupField: NSView!
    private var hostIDs: [String] = [""]
    private weak var modal: HModal?
    private var committed = false
    private let save: (SnippetDraft) -> Bool
    private let didSave: () -> Void

    init(draft: SnippetDraft, hosts: [(id: String, label: String)],
         save: @escaping (SnippetDraft) -> Bool, didSave: @escaping () -> Void) {
        objectID = draft.id; self.save = save; self.didSave = didSave
        super.init(frame: .zero)
        column.orientation = .vertical; column.alignment = .leading
        column.spacing = ModalLayout.bodySpacing
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        titleInput.stringValue = draft.title
        titleInput.setAccessibilityIdentifier("snip-title")
        titleInput.setAccessibilityLabel(L("标题"))
        append(field(L("标题"), formField(titleInput, placeholder: L("重启服务"))))

        command.editor.string = draft.body
        command.editor.setAccessibilityLabel(L("命令（支持 {{变量}} 占位）"))
        let codeBox = ModalFieldBox(frame: .zero)
        codeBox.setAccessibilityIdentifier("snip-body-box")
        command.translatesAutoresizingMaskIntoConstraints = false
        codeBox.addSubview(command)
        NSLayoutConstraint.activate([
            codeBox.heightAnchor.constraint(equalToConstant: 68),
            command.leadingAnchor.constraint(equalTo: codeBox.leadingAnchor, constant: 1),
            command.trailingAnchor.constraint(equalTo: codeBox.trailingAnchor, constant: -1),
            command.topAnchor.constraint(equalTo: codeBox.topAnchor, constant: 1),
            command.bottomAnchor.constraint(equalTo: codeBox.bottomAnchor, constant: -1),
        ])
        append(field(L("命令（支持 {{变量}} 占位）"), codeBox))

        scopeInput.addItems(withTitles: [L("全局"), L("指定主机"), L("指定分组")])
        scopeInput.setAccessibilityIdentifier("snip-scope")
        scopeInput.setAccessibilityLabel(L("作用范围"))
        scopeInput.target = self; scopeInput.action = #selector(scopeChanged)
        append(field(L("作用范围"), formField(scopeInput)))
        hostInput.addItem(withTitle: L("选择主机…"))
        for host in hosts { hostIDs.append(host.id); hostInput.addItem(withTitle: host.label) }
        hostInput.setAccessibilityIdentifier("snip-host")
        hostInput.setAccessibilityLabel(L("主机"))
        hostField = field(L("主机"), formField(hostInput)); append(hostField)
        groupInput.setAccessibilityIdentifier("snip-group")
        groupInput.setAccessibilityLabel(L("分组名"))
        groupField = field(L("分组名"), formField(groupInput, placeholder: L("分组名")))
        append(groupField)
        if draft.scope.hasPrefix("host:") {
            scopeInput.selectItem(at: 1)
            let id = String(draft.scope.dropFirst(5))
            if !hostIDs.contains(id) {
                // A host may be absent from this device's current sync scope.
                // Editing the command must not silently rebind it to host #1.
                hostIDs.append(id); hostInput.addItem(withTitle: id)
            }
            hostInput.selectItem(at: hostIDs.firstIndex(of: id) ?? 0)
        } else if draft.scope.hasPrefix("group:") {
            scopeInput.selectItem(at: 2)
            groupInput.stringValue = String(draft.scope.dropFirst(6))
        }

        let runLabel = NSTextField(labelWithString: L("发送后回车运行"))
        runLabel.font = .systemFont(ofSize: 13); runLabel.hbText = "text"
        runInput.setAccessibilityIdentifier("snip-run")
        runInput.setAccessibilityLabel(L("发送后回车运行"))
        runInput.setOn(draft.run)
        runInput.widthAnchor.constraint(equalToConstant: 38).isActive = true
        runInput.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let runRow = NSStackView(views: [runLabel, NSView(), runInput])
        runRow.orientation = .horizontal; runRow.alignment = .centerY; runRow.spacing = 10
        append(runRow)
        let help = vWrappedLabel(L("变量形如 {{name}} 或 {{name=默认}}"),
            font: .systemFont(ofSize: 11.5), token: "text3")
        append(help)
        error.font = .systemFont(ofSize: 11.5); error.hbText = "red"
        error.setAccessibilityIdentifier("snip-error")
        error.isHidden = true; append(error)
        scopeChanged()
    }
    required init?(coder: NSCoder) { nil }
    private func append(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        column.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }
    private func field(_ title: String, _ input: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold); label.hbText = "text2"
        let group = VFlippedStack()
        group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
        group.addArrangedSubview(label)
        input.translatesAutoresizingMaskIntoConstraints = false
        group.addArrangedSubview(input)
        input.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        return group
    }
    func install(in modal: HModal) {
        self.modal = modal
        modal.addBody(self)
        modal.addFootBtn(L("取消"), accept: false, id: "snip-cancel")
        let button = modal.addFootBtn(L("保存"), style: .primary, id: "snip-save") { [weak self] in
            self?.submit()
        }
        // Return belongs to the multiline command editor; Cmd-Return saves.
        button.keyEquivalent = "\r"; button.keyEquivalentModifierMask = .command
        button.toolTip = L("保存") + " (⌘↩)"
    }
    @objc private func scopeChanged() {
        hostField.isHidden = scopeInput.indexOfSelectedItem != 1
        groupField.isHidden = scopeInput.indexOfSelectedItem != 2
        reflow()
    }
    private func reflow() { needsLayout = true; (modal?.window as? ModalWindow)?.refit() }
    private func showError(_ message: String) {
        error.stringValue = message; error.isHidden = message.isEmpty; reflow()
    }
    private func submit() {
        guard !committed, let modal, modal.window?.sheetParent != nil,
              modal.window?.attachedSheet == nil else { return }
        var scope = "global"
        switch scopeInput.indexOfSelectedItem {
        case 1:
            let index = hostInput.indexOfSelectedItem
            guard hostIDs.indices.contains(index), !hostIDs[index].isEmpty else {
                showError(L("请选择代码片段的目标主机")); return
            }
            scope = "host:" + hostIDs[index]
        case 2:
            guard !groupInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                showError(L("请输入代码片段的分组名")); return
            }
            scope = "group:" + groupInput.stringValue
        default: break
        }
        let draft = SnippetDraft(id: objectID, title: titleInput.stringValue,
            body: command.editor.string, scope: scope, run: runInput.isOn)
        guard save(draft) else {
            showError(L("保存代码片段失败，请重试。输入内容已保留。")); return
        }
        committed = true
        modal.dismiss(true)
        didSave()
    }
}
