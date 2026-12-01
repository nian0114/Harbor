import AppKit
import HarborKit

/// Native text editing with visual tracking; never inserts or strips characters
/// while typing, so paste, selection and marked text keep their normal behavior.
final class SharePairingCodeField: NSTextField {
    init() {
        super.init(frame: .zero)
        setAccessibilityIdentifier("join-code")
        font = .systemFont(ofSize: 17)
        allowsEditingTextAttributes = true
        placeholderAttributedString = NSAttributedString(string: "482 913", attributes: [
            .font: font!, .kern: 5, .foregroundColor: Theme.dyn("text3")])
        applyTextStyle()
    }
    required init?(coder: NSCoder) { nil }
    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification); applyTextStyle()
    }
    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification); applyTextStyle()
    }
    func applyTextStyle() {
        font = .systemFont(ofSize: 17)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font!, .kern: 5, .foregroundColor: Theme.dyn("text")]
        if let editor = currentEditor() as? NSTextView {
            guard !editor.hasMarkedText() else { return }
            let selection = editor.selectedRanges
            editor.textStorage?.addAttributes(attributes, range: NSRange(location: 0, length: (editor.string as NSString).length))
            editor.typingAttributes = attributes
            editor.selectedRanges = selection
        } else {
            attributedStringValue = NSAttributedString(string: stringValue, attributes: attributes)
        }
    }
}
