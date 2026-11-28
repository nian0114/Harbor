import AppKit
import HarborKit

enum SftpPrompt {
    @discardableResult
    static func present(title: String, label: String, initial: String, id: String,
                        in window: NSWindow?, done: @escaping (String?) -> Void) -> HModal {
        let modal = HModal(title: title, width: 420)
        let group = VFlippedStack()
        group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 12, weight: .semibold); caption.hbText = "text2"
        let field = NSTextField(string: initial)
        field.setAccessibilityIdentifier(id); field.setAccessibilityLabel(label)
        let input = formField(field)
        for item in [caption, input] {
            item.translatesAutoresizingMaskIntoConstraints = false
            group.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        }
        input.heightAnchor.constraint(equalToConstant: 36).isActive = true
        modal.addBody(group)
        modal.addFootBtn(L("取消"), accept: false)
        let accept = modal.addFootBtn(L("确定"), style: .primary, accept: true)
        field.cell?.sendsActionOnEndEditing = false
        field.target = accept; field.action = #selector(NSButton.performClick(_:))
        modal.present(kind: id, in: window) { ok in done(ok ? field.stringValue : nil) }
        field.window?.makeFirstResponder(field)
        field.selectText(nil)
        return modal
    }
}
