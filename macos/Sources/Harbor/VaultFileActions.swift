import AppKit
import UniformTypeIdentifiers
import HarborKit

enum VaultFileActions {
    static func export(_ kind: VaultExport.Kind, from source: NSView, path: String? = nil) {
        let feedback = source.window?.contentView ?? source
        guard let vault = Vault.shared.vault else {
            OperationFeedback.info(L("无法读取导出内容"), in: feedback, kind: .err); return
        }
        let file: VaultExport
        do { file = try VaultExport(vault: vault, kind: kind) }
        catch {
            OperationFeedback.info(L("无法读取导出内容"), in: feedback, kind: .err); return
        }
        if kind == .publicKeys && file.count == 0 {
            OperationFeedback.info(L("没有可导出的公钥"), in: feedback); return
        }
        let write: (URL) -> Void = { url in
            OperationFeedback.write(file.text, to: url,
                success: receipt(file, filename: url.lastPathComponent), in: feedback)
        }
        if let path { write(URL(fileURLWithPath: path)); return }
        guard let window = source.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.filename
        switch kind {
        case .hosts, .snippets, .forwards, .logsJSON: panel.allowedContentTypes = [.json]
        case .logsCSV: panel.allowedContentTypes = [.commaSeparatedText]
        case .publicKeys: panel.allowedContentTypes = [.plainText]
        case .knownHosts: break
        }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            write(url)
        }
    }

    private static func receipt(_ file: VaultExport, filename: String) -> String {
        switch file.kind {
        case .hosts:
            return String(format: L("已导出 %d 台主机到 %@（不含私钥、密码和 Local 主机）"), file.count, filename)
        case .snippets:
            return String(format: L("已导出 %d 条 Snippet 到 %@"), file.count, filename)
        case .forwards:
            return String(format: L("已导出 %d 条转发规则到 %@"), file.count, filename)
        case .publicKeys:
            return String(format: L("已导出 %d 条公钥到 %@（私钥永不导出）"), file.count, filename)
        case .knownHosts:
            return String(format: L("已导出 %d 条 Known Host 到 %@"), file.count, filename)
        case .logsCSV, .logsJSON:
            return String(format: L("已导出 %d 条日志到 %@（全部记录）"), file.count, filename)
        }
    }
}
