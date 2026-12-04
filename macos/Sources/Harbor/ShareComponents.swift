import AppKit
import HarborKit

final class ShareEnableRow: NSView {
    let toggle = VSwitch()
    let titleLabel = vLabel(L("开启云端共享"), bold: true)
    let detail = vWrappedLabel(L("经 Relay 端到端加密转发，服务端无法解密画面（零知识）"),
        font: .systemFont(ofSize: 11.5), token: "text3", lineHeight: 16.675)
    init(target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        titleLabel.font = .systemFont(ofSize: 13, weight: .bold)
        let labels = NSStackView(views: [titleLabel, detail])
        labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 2
        toggle.target = target; toggle.action = action
        toggle.setAccessibilityIdentifier("share-enable")
        toggle.setAccessibilityLabel(L("开启云端共享"))
        [labels, toggle].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: leadingAnchor),
            labels.trailingAnchor.constraint(equalTo: toggle.leadingAnchor, constant: -10),
            labels.topAnchor.constraint(equalTo: topAnchor), labels.bottomAnchor.constraint(equalTo: bottomAnchor),
            detail.widthAnchor.constraint(equalTo: labels.widthAnchor),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor), toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggle.widthAnchor.constraint(equalToConstant: 38), toggle.heightAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

/// Preserve permission/action widths and truncate only the participant's name.
final class ShareParticipantRow: NSView {
    let nameLabel: NSTextField
    let icon: NSImageView
    let pill: VPill
    let removeButton = HBtn(L("移除"), style: .danger, sm: true)
    private(set) var iconName: String
    private var last: Bool
    private let participantID: UInt32
    private var height: NSLayoutConstraint!
    static func deviceIcon(_ device: String) -> String {
        let text = device.lowercased()
        if ["android", "iphone", "ipad", "pixel", "phone"].contains(where: text.contains) { return "phone" }
        if ["mac", "windows", "linux", "laptop", "desktop"].contains(where: text.contains) { return "laptop" }
        return "monitor"
    }
    init(part: ShareService.Part, last: Bool, onRemove: @escaping () -> Void) {
        self.last = last
        participantID = part.id
        iconName = Self.deviceIcon(part.device)
        icon = NSImageView(image: hbIcon(iconName, size: 16, tint: Theme.dyn("text2")))
        let name = [part.name, part.device].filter { !$0.isEmpty }.joined(separator: " · ")
        nameLabel = vLabel(name)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.toolTip = name
        pill = VPill(ShareKit.partPermName(part.canInput), kind: part.canInput ? .on : .off, dot: false)
        super.init(frame: .zero)
        setAccessibilityIdentifier("share-participant-\(part.id)")
        nameLabel.setAccessibilityIdentifier("share-participant-name-\(part.id)")
        pill.setAccessibilityIdentifier("share-participant-permission-\(part.id)")
        removeButton.setAccessibilityIdentifier("share-kick-\(part.id)")
        removeButton.setAccessibilityLabel(String(format: L("移除参与者 %@"), part.name))
        removeButton.onTap = onRemove
        [icon, nameLabel, pill, removeButton].forEach { addSubview($0) }
        height = heightAnchor.constraint(equalToConstant: intrinsicContentSize.height)
        height.isActive = true
    }
    func update(part: ShareService.Part, last: Bool) {
        precondition(part.id == participantID)
        self.last = last
        let name = [part.name, part.device].filter { !$0.isEmpty }.joined(separator: " · ")
        nameLabel.stringValue = name; nameLabel.toolTip = name
        iconName = Self.deviceIcon(part.device)
        icon.image = hbIcon(iconName, size: 16, tint: Theme.dyn("text2"))
        pill.setText(ShareKit.partPermName(part.canInput), kind: part.canInput ? .on : .off)
        removeButton.setAccessibilityLabel(String(format: L("移除参与者 %@"), part.name))
        height.constant = intrinsicContentSize.height
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 18+27+(last ? 0 : 1)) }
    override func layout() {
        super.layout()
        let center = bounds.midY + (last ? 0 : 0.5)
        let buttonWidth = ceil(removeButton.intrinsicContentSize.width)+20
        removeButton.frame = NSRect(x: bounds.maxX-buttonWidth, y: center-13.5, width: buttonWidth, height: 27)
        let size = pill.intrinsicContentSize
        icon.frame = NSRect(x: 0, y: center-8, width: 16, height: 16)
        let available = max(0,removeButton.frame.minX-10-size.width-10-26)
        let nameWidth = min(ceil(nameLabel.intrinsicContentSize.width),available)
        nameLabel.frame = nameLabel.frame(forAlignmentRect: NSRect(x: 26, y: center-8, width: nameWidth, height: 16))
        // The permission belongs to the participant's identity. Only the gap
        // after the pill expands; the remove button retains its own width.
        pill.frame = NSRect(x:26+nameWidth+10,y:center-size.height/2,width:size.width,height:size.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !last else { return }
        Theme.color("participantLine").setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// The real peer title and permission can arrive after the WebSocket opens.
final class SharePeerBanner: NSView {
    let icon = NSImageView(image: hbIcon("broadcast", size: 14, tint: Theme.dyn("peerBannerFg")))
    let titleLabel = vLabel("")
    let statusLabel = vLabel("")
    let leave = HBtn(L("离开"), sm: true)
    private let line = NSView()
    init(onLeave: @escaping () -> Void) {
        super.init(frame: .zero)
        setAccessibilityIdentifier("share-peer-banner")
        wantsLayer = true; layer?.hbBg = "peerBanner"
        line.wantsLayer = true; line.layer?.hbBg = "peerBannerLine"
        [titleLabel, statusLabel].forEach { $0.font = .systemFont(ofSize: 12); $0.hbText = "peerBannerFg" }
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setAccessibilityIdentifier("share-peer-title")
        statusLabel.setAccessibilityIdentifier("share-peer-permission")
        leave.setAccessibilityIdentifier("share-leave"); leave.onTap = onLeave
        [icon, titleLabel, statusLabel, leave, line].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize {
        NSSize(width:NSView.noIntrinsicMetric, height:max(14, titleLabel.intrinsicContentSize.height,
            statusLabel.intrinsicContentSize.height, leave.paddedContentSize.height)+13)
    }
    func update(title: String?, collab: Bool, ready: Bool, ended: Bool = false) {
        let actual = title?.isEmpty == false ? title! : L("共享会话")
        titleLabel.stringValue = ended ? L("共享已结束") + " · " + actual
            : ready ? L("正在观看 ") + actual : L("正在连接共享会话…")
        titleLabel.toolTip = titleLabel.stringValue
        statusLabel.stringValue = "· " + ShareKit.permName(collab) + " · E2EE Relay"
        invalidateIntrinsicContentSize(); needsLayout = true
    }
    override func layout() {
        super.layout()
        let center = (bounds.height+1)/2
        let width = ceil(leave.intrinsicContentSize.width)+20
        let height = leave.paddedContentSize.height
        leave.frame = NSRect(x: bounds.maxX-14-width, y: center-height/2, width: width, height: height)
        let statusWidth = ceil(statusLabel.intrinsicContentSize.width)
        statusLabel.frame = statusLabel.frame(forAlignmentRect: NSRect(x: leave.frame.minX-8-statusWidth, y: center-8, width: statusWidth, height: 16))
        icon.frame = NSRect(x: 14, y: center-7, width: 14, height: 14)
        let statusX = statusLabel.alignmentRect(forFrame: statusLabel.frame).minX
        titleLabel.frame = titleLabel.frame(forAlignmentRect: NSRect(x: 36, y: center-8, width: max(0, statusX-8-36), height: 16))
        line.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
    }
}

final class SharePairingCodeLabel: VWrappingLabel {
    init() {
        super.init(frame: .zero)
        isEditable = false; isBordered = false; drawsBackground = false
        isSelectable = true; allowsEditingTextAttributes = true; usesGrayscaleText = true
        cell?.wraps = true; cell?.usesSingleLineMode = false
        lineBreakMode = .byCharWrapping; maximumNumberOfLines = 0
        setAccessibilityIdentifier("share-code")
        setCode("")
    }
    required init?(coder: NSCoder) { nil }
    func setCode(_ raw: String) {
        font = vCodeFont(size: 17)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.minimumLineHeight = 20; paragraph.maximumLineHeight = 20
        attributedStringValue = NSAttributedString(string: ShareKit.codeFmt(raw), attributes: [
            .font: font!, .kern: 5, .foregroundColor: Theme.dyn("text"), .paragraphStyle: paragraph])
        invalidateIntrinsicContentSize()
        superview?.needsLayout = true
    }
}
