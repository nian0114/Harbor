import AppKit
import HarborKit

/// Undo belongs to the window, so navigation cannot hide a pending deletion.
/// OperationFeedback presents the shared card without changing the undo transaction.
enum DeletionFeedback {
    static func delete(id: String, type: String, title: String, from view: NSView,
                       onDeleted: () -> Void = {}, onUndo: @escaping () -> Void = {},
                       clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                       didChange: @escaping () -> Void) {
        guard let window = view.window, let vault = Vault.shared.vault else { return }
        do {
            let transaction = try VaultDeletion(vault: vault, id: id, type: type, deferUndoWindow: true, clock: clock)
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
                }, onDismiss: { transaction.expire() },
                onStart: { transaction.beginUndoWindow(endingAt: $0) }, clock: clock)
            show(toast, in: window)
        } catch {
            show(SftpToast(text: L("删除失败，数据未更改"), ttl: 6), in: window)
        }
    }

    private static func show(_ toast: SftpToast, in window: NSWindow) {
        guard let root = window.contentView else { toast.dismiss(); return }
        OperationFeedback.show(toast, from: root)
    }
}
