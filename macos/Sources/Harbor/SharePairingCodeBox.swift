import AppKit
import CoreText
import HarborKit

/// The prototype's two-span codebox. Regeneration belongs to the field header
/// so it cannot displace or hide the security explanation in this surface.
final class SharePairingCodeBox: NSView {
    let codeLabel = SharePairingCodeLabel()
    let detail: VWrappingLabel
    private var codeWidth: NSLayoutConstraint!
    private var detailWidth: NSLayoutConstraint!
    init() {
        let font = vCodeFont(size: 11)
        detail = vWrappedLabel("", font: font, token: "text3", lineHeight: 16, breakMode: .byCharWrapping)
        super.init(frame: .zero)
        detail.attributedStringValue = vSystemText(L("E2EE 密钥经配对码 PAKE 交换"), font: font,
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 11) ?? font,
            lineHeight: 16, breakMode: .byCharWrapping)
        detail.usesGrayscaleText = true
        wantsLayer = true; layer?.cornerRadius = 9; layer?.borderWidth = 1
        layer?.hbBg = "subtle"; layer?.hbBorder = "line"
        [codeLabel, detail].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        codeWidth = codeLabel.widthAnchor.constraint(equalToConstant: 0)
        detailWidth = detail.widthAnchor.constraint(equalToConstant: 0)
        let spacing = detail.leadingAnchor.constraint(greaterThanOrEqualTo: codeLabel.trailingAnchor, constant: 8)
        // A parent can solve its new width before setFrameSize updates both
        // span bases. Yield this gap for that intermediate solve, not a width
        // or text constraint; the final flex calculation restores all 8px.
        spacing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            codeWidth, detailWidth,
            codeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            spacing,
            codeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            detail.centerYAnchor.constraint(equalTo: centerYAnchor),
            codeLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 11),
            codeLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),
            detail.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 11),
            detail.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),
        ])
    }
    required init?(coder: NSCoder) { nil }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize); updateWidths()
    }
    override func layout() {
        updateWidths(); super.layout()
    }
    private func updateWidths() {
        guard bounds.width > 36 else { return }
        // CSS flex-shrink:1 distributes a deficit by each span's base width;
        // when there is room, justify-content:space-between expands only the gap.
        func naturalWidth(_ label: NSTextField) -> CGFloat {
            let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(label.attributedStringValue), nil, nil, nil)
            // Native text cells can wrap at a fractional natural width.
            // Reserve the complete point before applying flex shrink.
            return ceil(CGFloat(width))
        }
        let code = naturalWidth(codeLabel), text = naturalWidth(detail), total = code+text
        let available = max(0, bounds.width-36)
        let factor = total > 0 ? min(1, available/total) : 1
        let nextCode = (code*factor*64).rounded()/64
        let nextText = factor < 1 ? available-nextCode : text
        guard codeWidth.constant != nextCode || detailWidth.constant != nextText else { return }
        // Replace the pair together: an old wide span plus the new narrow
        // sibling would briefly exceed the row while the solver updates.
        NSLayoutConstraint.deactivate([codeWidth, detailWidth])
        codeWidth.constant = nextCode; detailWidth.constant = nextText
        NSLayoutConstraint.activate([codeWidth, detailWidth])
    }
}
