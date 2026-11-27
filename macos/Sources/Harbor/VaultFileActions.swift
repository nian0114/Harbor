import AppKit
import UniformTypeIdentifiers
import HarborKit

enum VaultFileActions {
    static func importFile(_ kind: VaultImport.Kind, from source: NSView, path: String? = nil,
                           reload: @escaping () -> Void) {
        let feedback = source.window?.contentView ?? source
        let load: (URL) -> Void = { url in
            guard let vault = Vault.shared.vault else {
                OperationFeedback.info(L("Vault 尚未就绪，无法导入"), in: feedback, kind: .err); return
            }
            let report = VaultImport(vault: vault, kind: kind, url: url)
            reload()
            show(report, in: feedback)
        }
        if let path { load(URL(fileURLWithPath: path)); return }
        guard let window = source.window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if kind == .hosts || kind == .snippets { panel.allowedContentTypes = [.json] }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            load(url)
        }
    }

    private static func show(_ report: VaultImport, in view: NSView) {
        var warnings = report.warnings
        warnings += report.invalidRows.map { String(format: L("第 %d 项缺少有效 title/body/scope，已跳过"), $0) }
        var body: String
        if let failure = report.failure {
            switch failure {
            case .unreadable(let reason): body = String(format: L("无法读取文件：%@\n%@"), report.filename, reason)
            case .invalidJSON: body = String(format: L("JSON 解析失败，请检查格式：%@"), report.filename)
            case .invalidFormat: body = String(format: L("导入格式无效：%@"), report.filename)
            case .invalidSSHConfig: body = String(format: L("无法读取或解析 SSH 配置：%@"), report.filename)
            case .persistence:
                body = String(format: L("导入未完成：%@\n已写入 %d 条，跳过 %d 条。保存到 Vault 失败。"), report.filename,
                              report.created + report.jumps, report.skipped)
            }
        } else if report.created + report.jumps == 0 && (report.skipped == 0 || report.skipped == report.invalidRows.count) {
            body = String(format: L("未识别到有效条目：%@"), report.filename)
        } else {
            switch report.kind {
            case .sshConfig, .hosts:
                body = String(format: L("已导入 %d 台主机，新增 %d 台跳板，跳过 %d 台。\n%@"),
                              report.created, report.jumps, report.skipped, report.filename)
            case .snippets:
                body = String(format: L("已导入 %d 条 Snippet，跳过 %d 条。\n%@"), report.created, report.skipped, report.filename)
            case .knownHosts:
                body = String(format: L("已导入 %d 条 Known Host，跳过 %d 条。\n%@"), report.created, report.skipped, report.filename)
            }
        }
        if !warnings.isEmpty {
            body += "\n" + String(format: L("有 %d 条导入警告"), warnings.count)
        }
        let details: (() -> Void)? = warnings.isEmpty ? nil : { [weak view] in
            guard let window = view?.window else { return }
            let alert = NSAlert()
            alert.messageText = L("导入警告")
            alert.informativeText = report.filename
            alert.addButton(withTitle: L("关闭"))
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
            scroll.hasVerticalScroller = true
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false; text.isSelectable = true
            text.isVerticallyResizable = true; text.isHorizontallyResizable = false
            text.autoresizingMask = [.width]
            text.textContainerInset = NSSize(width: 6, height: 6)
            text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
            text.textContainer?.widthTracksTextView = true
            text.string = warnings.joined(separator: "\n\n")
            text.setSelectedRange(NSRange(location: 0, length: 0))
            scroll.documentView = text
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
            alert.accessoryView = scroll
            DialogRegistry.shared.present(alert: alert, kind: "import-warnings", in: window) { _ in }
        }
        OperationFeedback.show(SftpToast(text: body, kind: report.failure == nil ? .info : .err,
            action: details == nil ? nil : L("查看警告"), ttl: 6, onAction: details), from: view)
    }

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
