import AppKit
import HarborKit

/// The production share link field also supports an isolated clipboard in tests;
/// supplying a fixture link here does not create or claim a live shared session.
final class ShareLinkField: NSView {
    let label = NSTextField(labelWithString: "")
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
        label.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        label.hbText = "text"; label.lineBreakMode = .byTruncatingMiddle
        label.isSelectable = true; label.setAccessibilityIdentifier("share-link")
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label); addSubview(copyButton)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            label.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            copyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 42),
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
