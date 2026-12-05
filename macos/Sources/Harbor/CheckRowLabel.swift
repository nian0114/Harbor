import AppKit
import HarborKit

/// Typography for actual .check-row text only. A standalone .cr-sub outside
/// that selector does not inherit its11.5px/text3 declaration.
final class CheckRowLabel: VWrappingLabel {
    enum Role { case title, boldTitle, detail }
    private let role: Role
    private var updating = false
    override var stringValue: String { didSet { refresh() } }
    init(_ text: String, role: Role) {
        self.role = role
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBordered = false; drawsBackground = false
        maximumNumberOfLines = 0; lineBreakMode = .byWordWrapping
        usesGrayscaleText = true; usesRoundedTextBaseline = role == .detail
        hbText = role == .detail ? "text3" : "text"
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stringValue = text
        refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refresh() {
        guard !updating else { return }
        updating = true
        let size: CGFloat = role == .detail ? 11.5 : 13
        let base = NSFont.systemFont(ofSize: size, weight: role == .boldTitle ? .bold : .regular)
        font = base
        let name = role == .boldTitle ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        attributedStringValue = vSystemText(stringValue, font: base,
            fallbackFont: NSFont(name: name, size: size) ?? base)
        invalidateIntrinsicContentSize(); needsDisplay = true
        updating = false
    }
}
