import AppKit
import HarborKit

/// Undo belongs to the window, so navigation cannot hide a pending deletion.
/// The existing operation toast is retained; its visual unification is separate.
enum DeletionFeedback {
    static func delete(id: String, type: String, title: String, from view: NSView,
                       onDeleted: () -> Void = {}, onUndo: @escaping () -> Void = {},
                       didChange: @escaping () -> Void) {
        guard let window = view.window, let vault = Vault.shared.vault else { return }
        do {
            let transaction = try VaultDeletion(vault: vault, id: id, type: type)
            onDeleted()
            didChange()
            let toast = SftpToast(text: String(format: L("已删除 %@"), title),
                action: L("撤销"), ttl: 9, onAction: { [weak window] in
                    do {
                        try transaction.undo()
                        didChange(); onUndo()
                    } catch {
                        if let window { show(SftpToast(text: L("撤销失败，数据未恢复"), ttl: 6), in: window) }
                    }
                }, onDismiss: { transaction.expire() })
            show(toast, in: window)
        } catch {
            show(SftpToast(text: L("删除失败，数据未更改"), ttl: 6), in: window)
        }
    }

    private static func show(_ toast: SftpToast, in window: NSWindow) {
        guard let root = window.contentView else { return }
        let stack: NSStackView
        if let existing = root.subviews.first(where: {
            $0.accessibilityIdentifier() == "vault-delete-toasts"
        }) as? NSStackView { stack = existing }
        else {
            stack = NSStackView()
            stack.orientation = .vertical; stack.alignment = .trailing; stack.spacing = 10
            stack.setAccessibilityIdentifier("vault-delete-toasts")
            stack.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
                stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 60),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 14),
            ])
        }
        toast.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(toast)
        toast.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -28).isActive = true
    }
}
