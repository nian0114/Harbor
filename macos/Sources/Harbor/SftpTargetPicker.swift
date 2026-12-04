import AppKit
import CoreText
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
        let scroll = SftpTargetScroll()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 476, height: 0))
        scroll.documentView = document
        var rowY: CGFloat = 10
        func row(_ title: String, subtitle: String, os: String,
                 target: TransferTargetIntent.Target, index: Int) {
            let button = SftpTargetRow(title: title, subtitle: subtitle, os: os, local: target == .local)
            button.frame = NSRect(x: 14, y: rowY, width: 448, height: button.preferredHeight)
            rowY = button.frame.maxY + 10
            button.setAccessibilityIdentifier(target == .local ? "sftp-target-local" : "sftp-target-" + hosts[index - 1].id)
            button.setAccessibilityLabel(title + " · " + subtitle)
            button.onTap = { [weak self] in
                guard let self else { return }
                self.modal.dismiss(true, afterDismiss: { [weak self] in self?.choose(target) })
            }
            document.addSubview(button)
        }
        row(L("本地") + " · " + NSHomeDirectory(), subtitle: L("本机文件系统"), os: "local", target: .local, index: 0)
        for (index, host) in hosts.enumerated() {
            row(host.label, subtitle: L("SSH · SFTP 子系统"), os: host.os.isEmpty ? "generic" : host.os,
                target: .ssh(host.id), index: index + 1)
        }
        document.setFrameSize(NSSize(width: 476, height: rowY))
        scroll.heightAnchor.constraint(equalToConstant: min(320, rowY)).isActive = true
        modal.addBody(scroll)
        modal.present(kind: "sftp-target", in: window) { [weak self] accepted in
            if !accepted { self?.cancel() }
        }
    }
    func dismiss() { modal.dismiss(false) }
}

/// The text column uses natural CSS line boxes, without NSTextFieldCell insets.
final class SftpTargetRow: HostItem {
    let name = WorkspaceChromeLabel(labelWithString: "")
    let subtitle = WorkspaceChromeLabel(labelWithString: "")
    private let tile = NSView()
    private static let contentFont: NSFont = {
        let base = NSFont.systemFont(ofSize: 14)
        guard let url = CTFontCopyAttribute(base, kCTFontURLAttribute) as? URL,
              let provider = CGDataProvider(url: url as CFURL), let graphics = CGFont(provider) else { return base }
        // The full system face retains Latin punctuation; the UI face sends
        // the middle dot to a wider fallback even at the same Regular weight.
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [NSNumber(value: 0x77676874): 400]] as CFDictionary)
        return CTFontCreateWithGraphicsFont(graphics, 14, nil, descriptor) as NSFont
    }()
    var preferredHeight: CGFloat {
        20 + max(38, name.intrinsicContentSize.height + subtitle.intrinsicContentSize.height)
    }
    init(title: String, subtitle: String, os: String, local: Bool) {
        super.init()
        name.stringValue = title; self.subtitle.stringValue = subtitle
        for label in [name, self.subtitle] {
            label.font = Self.contentFont
            label.explicitFallbackFont = NSFont(name: "PingFangSC-Regular", size: 14)
            label.usesGrayscaleAntialiasing = true
            label.hbText = "text"
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = label.stringValue
            addSubview(label)
        }
        tile.wantsLayer = true; tile.layer?.cornerRadius = 10
        // The transfer modal uses .local or .ubuntu containers while its
        // glyph retains the real OS, including generic SSH destinations.
        tile.layer?.hbBgResolver = {
            (local ? Theme.RGBA(0x3b4559) : Theme.c("ubuntu")).color.cgColor
        }
        let image = NSImageView(frame: NSRect(x: 9, y: 9, width: 20, height: 20))
        image.image = hbIcon(osTile(os).icon, size: 20, tint: .white)
        tile.addSubview(image); addSubview(tile)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        tile.frame = NSRect(x: 12, y: (bounds.height-38)/2, width: 38, height: 38)
        let titleHeight = name.intrinsicContentSize.height, subHeight = subtitle.intrinsicContentSize.height
        let top = (bounds.height-titleHeight-subHeight)/2
        let width = max(0, bounds.width-74)
        name.frame = NSRect(x: 62, y: isFlipped ? top : bounds.height-top-titleHeight, width: width, height: titleHeight)
        subtitle.frame = NSRect(x: 62, y: isFlipped ? top+titleHeight : bounds.height-top-titleHeight-subHeight,
                                width: width, height: subHeight)
    }
}

/// A sheet starts at zero width. Size from its settled clip viewport instead of
/// adding the first autoresize delta to the document's provisional 476pt width.
final class SftpTargetScroll: NSScrollView {
    override func layout() {
        super.layout()
        guard let document = documentView else { return }
        let width = contentSize.width
        document.setFrameSize(NSSize(width:width,height:document.frame.height))
        for row in document.subviews {
            row.setFrameSize(NSSize(width:max(0,width-28),height:row.frame.height))
            row.needsLayout = true
            row.layoutSubtreeIfNeeded()
        }
    }
}
