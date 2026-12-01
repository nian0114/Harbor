import AppKit
import HarborKit

final class SftpTargetPicker {
    private let modal: HModal
    private let choose: (TransferTargetIntent.Target) -> Void
    private let cancel: () -> Void

    init(names: [String], sourceHostID: String?, window: NSWindow,
         choose: @escaping (TransferTargetIntent.Target) -> Void, cancel: @escaping () -> Void) {
        self.choose = choose; self.cancel = cancel
        let title = names.count == 1 ? String(format: L("传输 %@ 到…"), names[0])
            : String(format: L("传输 %d 个项目到…"), names.count)
        modal = HModal(title: title)
        let store = HostStore(); store.reload()
        let hosts = store.hosts.filter { $0.id != sourceHostID && HostRoutes.isSSH($0)
            && HostRoutes.validate([$0.id], targetID: nil, hosts: store.hosts) == nil }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        scroll.drawsBackground = false
        scroll.heightAnchor.constraint(equalToConstant: min(320, CGFloat(hosts.count + 1) * 68 + 20)).isActive = true
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 476,
            height: CGFloat(hosts.count + 1) * 68 + 20))
        document.autoresizingMask = [.width]
        scroll.documentView = document
        func row(_ title: String, subtitle: String, os: String,
                 target: TransferTargetIntent.Target, index: Int) {
            let button = HostItem()
            button.frame = NSRect(x: 14, y: 10 + CGFloat(index) * 68, width: 448, height: 58)
            button.autoresizingMask = [.width]
            button.setAccessibilityIdentifier(target == .local ? "sftp-target-local" : "sftp-target-" + hosts[index - 1].id)
            button.setAccessibilityLabel(title + " · " + subtitle)
            button.onTap = { [weak self] in
                guard let self else { return }
                self.modal.dismiss(true, afterDismiss: { [weak self] in self?.choose(target) })
            }
            let style = osTile(os)
            let tile = NSView(frame: NSRect(x: 12, y: 10, width: 38, height: 38))
            tile.wantsLayer = true
            tile.layer?.cornerRadius = 10
            tile.layer?.backgroundColor = style.bg.color.cgColor
            let image = NSImageView(frame: NSRect(x: 9, y: 9, width: 20, height: 20))
            image.image = hbIcon(style.icon, size: 20, tint: .white)
            tile.addSubview(image)
            button.addSubview(tile)
            for (text, y, size, weight, token) in [
                (title, CGFloat(button.isFlipped ? 10 : 30), CGFloat(13.5), NSFont.Weight.semibold, "text"),
                (subtitle, CGFloat(button.isFlipped ? 30 : 10), CGFloat(12), NSFont.Weight.regular, "text3")
            ] {
                let label = NSTextField(labelWithString: text)
                label.font = .systemFont(ofSize: size, weight: weight)
                label.hbText = token
                label.lineBreakMode = .byTruncatingTail
                label.frame = NSRect(x: 62, y: y, width: 374, height: 18)
                label.autoresizingMask = [.width]
                button.addSubview(label)
            }
            document.addSubview(button)
        }
        row(L("本地") + " · " + NSHomeDirectory(), subtitle: L("本机文件系统"), os: "local", target: .local, index: 0)
        for (index, host) in hosts.enumerated() {
            row(host.label, subtitle: L("SSH · SFTP 子系统"), os: host.os.isEmpty ? "generic" : host.os,
                target: .ssh(host.id), index: index + 1)
        }
        modal.addBody(scroll)
        modal.present(kind: "sftp-target", in: window) { [weak self] accepted in
            if !accepted { self?.cancel() }
        }
    }
    func dismiss() { modal.dismiss(false) }
}
