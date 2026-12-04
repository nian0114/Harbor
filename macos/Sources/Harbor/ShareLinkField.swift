import AppKit
import HarborKit

/// The production share link field also supports an isolated clipboard in tests;
/// supplying a fixture link here does not create or claim a live shared session.
final class ShareLinkField: NSView {
    let label = vWrappedLabel("", font: vCodeFont(), token: "text", breakMode: .byCharWrapping)
    let copyButton = CopyButtonFeedback.button(id: "share-copy")
    private var feedback: CopyButtonFeedback!
    var link: String? {
        didSet {
            label.stringValue = link ?? ""
            copyButton.isEnabled = !(link ?? "").isEmpty
            if oldValue != link { feedback?.reset() }
        }
    }
    init(value: (() -> String?)? = nil, write: @escaping (String) -> Bool = { ClipboardCopy.write($0) }) {
        super.init(frame: .zero)
        wantsLayer = true; layer?.cornerRadius = 9; layer?.borderWidth = 1
        layer?.hbBg = "subtle"; layer?.hbBorder = "line"
        label.usesGrayscaleText = true
        label.isSelectable = true; label.setAccessibilityIdentifier("share-link")
        label.translatesAutoresizingMaskIntoConstraints = false
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label); addSubview(copyButton)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 11),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),
            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            copyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyButton.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 11),
            copyButton.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -11),
        ])
        copyButton.isEnabled = false
        feedback = CopyButtonFeedback(button: copyButton, duration: 1.5, value: { [weak self] in
            if let value { return value() }
            return self?.link
        }, write: write) { [weak self] in
            guard let self else { return }
            OperationFeedback.info(ClipboardCopy.failureMessage, in: self, kind: .err)
        }
    }
    required init?(coder: NSCoder) { nil }
}
