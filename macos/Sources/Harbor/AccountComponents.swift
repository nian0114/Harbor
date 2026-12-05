import AppKit
import HarborKit

final class AccountDeviceRow: NSView {
    let icon: NSImageView
    let nameLabel: PanelRowLabel
    let detailLabel: PanelRowLabel
    let currentTag: NSTextField?
    let revoke: HBtn?
    private let last: Bool
    init(device: SyncKit.DeviceInfo, last: Bool, onRevoke: @escaping () -> Void) {
        self.last = last
        let name = device.name.isEmpty ? L("设备") : device.name
        nameLabel = PanelRowLabel(name, role: .deviceName)
        nameLabel.lineBreakMode = .byTruncatingTail; nameLabel.toolTip = name
        let df = DateFormatter(); df.dateFormat = "MM-dd HH:mm"
        let seen = device.lastSeen > 0 ? df.string(from: Date(timeIntervalSince1970: TimeInterval(device.lastSeen)/1000)) : "—"
        detailLabel = PanelRowLabel([device.platform.isEmpty ? L("未知平台") : device.platform, L("上次活动")+" "+seen].joined(separator: " · "), role: .detail)
        detailLabel.lineBreakMode = .byTruncatingTail; detailLabel.toolTip = detailLabel.stringValue
        icon = NSImageView(image: hbIcon(device.platform.lowercased() == "android" ? "phone" : "laptop", size: 20, tint: Theme.dyn("text2")))
        currentTag = device.current ? hbTagLabel(L("当前"),inline:true) : nil
        revoke = device.current ? nil : HBtn(L("吊销"), style: .danger, sm: true)
        super.init(frame: .zero)
        setAccessibilityIdentifier("account-device-"+device.id)
        nameLabel.setAccessibilityIdentifier("account-device-name-"+device.id)
        [icon, nameLabel, detailLabel].forEach { addSubview($0) }
        if let currentTag { addSubview(currentTag) }
        if let revoke {
            PanelRowAction.configure(revoke)
            addSubview(revoke); revoke.setAccessibilityIdentifier("account-revoke-"+device.id)
            revoke.setAccessibilityLabel(String(format: L("吊销设备 %@"), name)); revoke.onTap = onRevoke
        }
        heightAnchor.constraint(equalToConstant: intrinsicContentSize.height).isActive = true
    }
    required init?(coder: NSCoder) { nil }
    private var titleHeight: CGFloat { max(nameLabel.naturalTextSize.height, currentTag?.intrinsicContentSize.height ?? 0) }
    override var intrinsicContentSize: NSSize {
        let content = max(20, titleHeight + detailLabel.naturalTextSize.height, revoke?.paddedContentSize.height ?? 0)
        return NSSize(width: NSView.noIntrinsicMetric, height: content + 20 + (last ? 0 : 1))
    }
    override func layout() {
        super.layout()
        let center = (bounds.height + (last ? 0 : 1)) / 2
        icon.frame = NSRect(x: 0, y: center-10, width: 20, height: 20)
        var end = bounds.maxX
        if let revoke {
            let size = revoke.paddedContentSize
            revoke.frame = NSRect(x: end-size.width, y: center-size.height/2, width: size.width, height: size.height)
            end = revoke.frame.minX-11
        }
        let tagWidth = currentTag?.intrinsicContentSize.width ?? 0
        let available = max(0, end-31-(currentTag == nil ? 0 : tagWidth+6))
        let nameWidth = min(available, nameLabel.naturalTextSize.width)
        let detailHeight = detailLabel.naturalTextSize.height
        let bottom = center-(titleHeight+detailHeight)/2
        nameLabel.frame = nameLabel.frame(forAlignmentRect: NSRect(x: 31, y: bottom+detailHeight+(titleHeight-nameLabel.naturalTextSize.height)/2, width: nameWidth, height: nameLabel.naturalTextSize.height))
        currentTag?.frame = NSRect(x: 31+nameWidth+6, y: bottom+detailHeight+(titleHeight-(currentTag?.intrinsicContentSize.height ?? 0))/2, width: tagWidth, height: currentTag?.intrinsicContentSize.height ?? 0)
        detailLabel.frame = detailLabel.frame(forAlignmentRect: NSRect(x: 31, y: bottom, width: max(0, end-31), height: detailHeight))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !last else { return }
        Theme.color("accountRowLine").setFill(); NSRect(x: 0,y: 0,width: bounds.width,height: 1).fill()
    }
}

final class AccountScopeRow: NSView {
    let label: PanelRowLabel
    let toggle = VSwitch(frame: .zero)
    private let last: Bool
    private let onToggle: (VSwitch) -> Void
    init(title: String, key: String, on: Bool, enabled: Bool = true, last: Bool, onToggle: @escaping (VSwitch) -> Void) {
        self.last = last; self.onToggle = onToggle
        label = PanelRowLabel(title, role: .name)
        label.lineBreakMode = .byTruncatingTail; label.toolTip = title
        super.init(frame: .zero)
        setAccessibilityIdentifier("account-scope-row-"+key)
        toggle.isOn = on; toggle.isEnabled = enabled
        toggle.identifier = NSUserInterfaceItemIdentifier(key)
        toggle.setAccessibilityIdentifier("sync-scope-"+key); toggle.setAccessibilityLabel(title)
        toggle.target = self; toggle.action = #selector(changed)
        addSubview(label); addSubview(toggle)
        heightAnchor.constraint(equalToConstant: intrinsicContentSize.height).isActive = true
    }
    required init?(coder: NSCoder) { nil }
    @objc private func changed() { guard toggle.isEnabled else { return }; onToggle(toggle) }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(22,label.naturalTextSize.height)+16+(last ? 0 : 1))
    }
    override func layout() {
        super.layout()
        let center = (bounds.height + (last ? 0 : 1))/2
        toggle.frame = NSRect(x: max(0,bounds.width-38),y: center-11,width: 38,height: 22)
        let height = label.naturalTextSize.height
        label.frame = label.frame(forAlignmentRect: NSRect(x: 0,y: center-height/2,width: max(0,toggle.frame.minX-8),height: height))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !last else { return }
        Theme.color("accountRowLine").setFill(); NSRect(x: 0,y: 0,width: bounds.width,height: 1).fill()
    }
}
