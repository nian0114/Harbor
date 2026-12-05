import AppKit
import HarborKit

/// The session check-row has its own13px bold title and11.5px description;
/// it is not a12px field caption. The switch centers on the entire text block.
final class RemoteAudioSettingsRow: NSView {
    private let titleLabel = VWrappingLabel(wrappingLabelWithString: "")
    private let detailLabel = VWrappingLabel(wrappingLabelWithString: "")
    private let toggle: VSwitch
    override var isFlipped: Bool { true }

    init(toggle: VSwitch) {
        self.toggle = toggle
        super.init(frame: .zero)
        setAccessibilityIdentifier("rd-audio-row")
        titleLabel.setAccessibilityIdentifier("rd-audio-title")
        detailLabel.setAccessibilityIdentifier("rd-audio-detail")
        titleLabel.hbText = "text"; detailLabel.hbText = "text3"
        detailLabel.usesRoundedTextBaseline = true
        for label in [titleLabel, detailLabel] {
            label.usesGrayscaleText = true; label.maximumNumberOfLines = 0
            label.lineBreakMode = .byWordWrapping; addSubview(label)
        }
        addSubview(toggle)
        configure(vnc: false)
    }
    required init?(coder: NSCoder) { nil }

    func configure(vnc: Bool) {
        let title = vnc ? L("VNC 不支持音频转发") : L("声音转发")
        let detail = vnc ? L("标准 VNC 没有通用音频通道") : L("开启后将远端桌面音频实时转发到本机播放")
        let titleFont = NSFont.systemFont(ofSize: 13, weight: .bold)
        let detailFont = NSFont.systemFont(ofSize: 11.5)
        titleLabel.font = titleFont; detailLabel.font = detailFont
        titleLabel.attributedStringValue = vSystemText(title, font: titleFont,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 13) ?? titleFont)
        detailLabel.attributedStringValue = vSystemText(detail, font: detailFont,
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 11.5) ?? detailFont)
        toggle.setAccessibilityLabel(title); toggle.setAccessibilityHelp(detail)
        invalidateIntrinsicContentSize(); needsLayout = true
    }
    private func textHeights(width: CGFloat) -> (CGFloat, CGFloat) {
        let available = max(1, width-38-10)
        titleLabel.preferredMaxLayoutWidth = available
        detailLabel.preferredMaxLayoutWidth = available
        return (ceil(titleLabel.intrinsicContentSize.height), ceil(detailLabel.intrinsicContentSize.height))
    }
    func requiredHeight(width: CGFloat) -> CGFloat {
        let (title, detail) = textHeights(width: width)
        return max(22, title+2+detail)
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: requiredHeight(width: bounds.width > 1 ? bounds.width : 474))
    }
    override func layout() {
        super.layout()
        let width = max(1, bounds.width-48), (title, detail) = textHeights(width: bounds.width)
        let top = (bounds.height-title-2-detail)/2
        layoutFormLabel(titleLabel, x: 0, y: top, width: width)
        layoutFormLabel(detailLabel, x: 0, y: top+title+2, width: width)
        toggle.frame = NSRect(x: bounds.width-38, y: (bounds.height-22)/2, width: 38, height: 22)
    }
}
