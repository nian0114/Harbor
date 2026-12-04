import AppKit
import HarborKit

final class AccountDeviceRow: NSView {
    let icon: NSImageView
    let nameLabel: NSTextField
    let detailLabel: NSTextField
    let currentTag: NSTextField?
    let revoke: HBtn?
    private let last: Bool
    init(device: SyncKit.DeviceInfo, last: Bool, onRevoke: @escaping () -> Void) {
        self.last = last
        let name = device.name.isEmpty ? L("设备") : device.name
        nameLabel = vLabel(name); nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail; nameLabel.toolTip = name
        let df = DateFormatter(); df.dateFormat = "MM-dd HH:mm"
        let seen = device.lastSeen > 0 ? df.string(from: Date(timeIntervalSince1970: TimeInterval(device.lastSeen)/1000)) : "—"
        detailLabel = vLabel([device.platform.isEmpty ? L("未知平台") : device.platform, L("上次活动")+" "+seen].joined(separator: " · "))
        detailLabel.font = .systemFont(ofSize: 11.5); detailLabel.hbText = "text3"
        detailLabel.lineBreakMode = .byTruncatingTail; detailLabel.toolTip = detailLabel.stringValue
        icon = NSImageView(image: hbIcon(device.platform.lowercased() == "android" ? "phone" : "laptop", size: 19, tint: Theme.dyn("text2")))
        currentTag = device.current ? hbTagLabel(L("当前"),inline:true) : nil
        revoke = device.current ? nil : HBtn(L("吊销"), style: .danger, sm: true)
        super.init(frame: .zero)
        setAccessibilityIdentifier("account-device-"+device.id)
        nameLabel.setAccessibilityIdentifier("account-device-name-"+device.id)
        [icon, nameLabel, detailLabel].forEach { addSubview($0) }
        if let currentTag { addSubview(currentTag) }
        if let revoke {
            addSubview(revoke); revoke.setAccessibilityIdentifier("account-revoke-"+device.id)
            revoke.setAccessibilityLabel(String(format: L("吊销设备 %@"), name)); revoke.onTap = onRevoke
        }
        heightAnchor.constraint(equalToConstant: intrinsicContentSize.height).isActive = true
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 54+(last ? 0 : 1)) }
    override func layout() {
        super.layout()
        let bottom: CGFloat = last ? 10 : 11
        icon.frame = NSRect(x: 0, y: bottom+7.5, width: 19, height: 19)
        var end = bounds.maxX
        if let revoke {
            let width = ceil(revoke.intrinsicContentSize.width)+20
            revoke.frame = NSRect(x: end-width, y: bottom+4, width: width, height: 26)
            end = revoke.frame.minX-11
        }
        let tagWidth = currentTag?.intrinsicContentSize.width ?? 0
        let available = max(0, end-30-(currentTag == nil ? 0 : tagWidth+6))
        let nameWidth = min(available, nameLabel.alignmentRect(forFrame: NSRect(origin: .zero, size: nameLabel.intrinsicContentSize)).width)
        nameLabel.frame = nameLabel.frame(forAlignmentRect: NSRect(x: 30, y: bottom+16, width: nameWidth, height: 18))
        currentTag?.frame = NSRect(x: 30+nameWidth+6, y: bottom+17, width: tagWidth, height: currentTag?.intrinsicContentSize.height ?? 0)
        detailLabel.frame = detailLabel.frame(forAlignmentRect: NSRect(x: 30, y: bottom, width: max(0, end-30), height: 14))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !last else { return }
        Theme.color("accountRowLine").setFill(); NSRect(x: 0,y: 0,width: bounds.width,height: 1).fill()
    }
}

final class AccountScopeRow: NSView {
    let label: NSTextField
    let toggle = VSwitch(frame: .zero)
    private let last: Bool
    private let onToggle: (VSwitch) -> Void
    init(title: String, key: String, on: Bool, enabled: Bool = true, last: Bool, onToggle: @escaping (VSwitch) -> Void) {
        self.last = last; self.onToggle = onToggle
        label = vLabel(title); label.font = .systemFont(ofSize: 13)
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
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 38+(last ? 0 : 1)) }
    override func layout() {
        super.layout()
        let bottom: CGFloat = last ? 8 : 9
        toggle.frame = NSRect(x: max(0,bounds.width-38),y: bottom,width: 38,height: 22)
        label.frame = label.frame(forAlignmentRect: NSRect(x: 0,y: bottom+3,width: max(0,toggle.frame.minX-8),height: 16))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !last else { return }
        Theme.color("accountRowLine").setFill(); NSRect(x: 0,y: 0,width: bounds.width,height: 1).fill()
    }
}
