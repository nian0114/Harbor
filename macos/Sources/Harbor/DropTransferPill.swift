import AppKit
import HarborKit

/// The content host already excludes the workbench status bar. Keep progress
/// and controls inside the current pane even when the workspace splits.
final class DropTransferPill: NSView {
    let label = VWrappingLabel(wrappingLabelWithString:"")
    let button = HBtn(L("取消"),style:.gray,sm:true)
    private let progress: NSView
    init(in host:NSView, progress:NSView = NSProgressIndicator(), extraAction:HBtn? = nil,
         identifier:String = "session-transfer-progress") {
        self.progress = progress
        super.init(frame:.zero)
        setAccessibilityIdentifier(identifier)
        wantsLayer = true; layer?.cornerRadius = 11; layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor; layer?.shadowOpacity = 0.48
        layer?.shadowOffset = CGSize(width:0,height:-14); layer?.shadowRadius = 18
        setStatus("blue")
        let material = NSVisualEffectView(), tint = NSView()
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        for view in [material,tint] {
            view.wantsLayer = true; view.layer?.cornerRadius = 11; view.layer?.masksToBounds = true
            view.autoresizingMask = [.width,.height]; addSubview(view)
        }
        tint.layer?.backgroundColor = Theme.RGBA(0x0e1626,0.94).color.cgColor
        label.font = .systemFont(ofSize:12,weight:.semibold); label.textColor = Theme.RGBA(0xe6effd).color
        label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        label.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let row = NSStackView(views:[label]); row.spacing = 8; row.alignment = .centerY
        if let extraAction { row.addArrangedSubview(extraAction) }
        row.addArrangedSubview(button)
        if let bar = progress as? NSProgressIndicator {
            label.maximumNumberOfLines = 2; label.lineBreakMode = .byTruncatingMiddle
            bar.style = .bar; bar.isIndeterminate = true; bar.startAnimation(nil)
        }
        for view in [row,progress] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        translatesAutoresizingMaskIntoConstraints = false; host.addSubview(self)
        let preferred = widthAnchor.constraint(equalToConstant:350); preferred.priority = NSLayoutConstraint.Priority(490)
        NSLayoutConstraint.activate([
            trailingAnchor.constraint(equalTo:host.trailingAnchor,constant:-14),
            bottomAnchor.constraint(equalTo:host.bottomAnchor,constant:-14),
            widthAnchor.constraint(lessThanOrEqualTo:host.widthAnchor,constant:-28),
            widthAnchor.constraint(lessThanOrEqualToConstant:350),preferred,
            row.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),
            row.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),
            row.topAnchor.constraint(equalTo:topAnchor,constant:10),
            progress.leadingAnchor.constraint(equalTo:row.leadingAnchor),progress.trailingAnchor.constraint(equalTo:row.trailingAnchor),
            progress.topAnchor.constraint(equalTo:row.bottomAnchor,constant:7),progress.heightAnchor.constraint(equalToConstant:4),
            progress.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-10)
        ])
        ViewEntrance.show(self,duration:0.18,offset:8,key:"harbor-drop-transfer")
    }
    required init?(coder:NSCoder) { nil }
    func setStatus(_ color:String) {
        switch color {
        case "green": layer?.borderColor = Theme.RGBA(0x34d399,0.45).color.cgColor
        case "red": layer?.borderColor = Theme.c("red").withAlpha(0.65).color.cgColor
        case "cancelled": layer?.borderColor = Theme.c("pending").withAlpha(0.55).color.cgColor
        default: layer?.borderColor = Theme.RGBA(0x74aee8,0.32).color.cgColor
        }
    }
    func update(upload job:SessionUploadJob) {
        guard let bar = progress as? NSProgressIndicator else { return }
        if job.finished {
            bar.stopAnimation(nil); bar.isIndeterminate = false; bar.doubleValue = job.state == .done ? 100 : 0
            setStatus(job.state == .done ? "green" : job.state == .cancelled ? "cancelled" : "red")
            label.stringValue = job.state == .done ? String(format:L("已上传 %d 项至 %@"),job.paths.count,job.resolvedDirectory ?? "~")
                : job.state == .cancelled ? L("上传已取消") : (job.error ?? L("文件传输失败"))
            button.titleText = L("关闭")
        } else {
            let bytes = ByteCountFormatter.string(fromByteCount:Int64(clamping:job.done),countStyle:.file)
            label.stringValue = job.state == .connecting ? L("正在连接文件传输…") : String(format:L("正在上传至 %@ · %@"),job.resolvedDirectory ?? "~",bytes)
            if job.total > 0 { bar.isIndeterminate = false; bar.doubleValue = Double(job.done)/Double(job.total)*100 }
        }
        label.toolTip = label.stringValue
    }
}
