import AppKit
import HarborKit

enum ClipboardCopy {
    static var failureMessage: String { L("复制失败，请手动选择复制") }
    static func write(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
    @discardableResult
    static func publish(_ text: String?, success: String, from view: NSView,
                        missing: String? = nil, write: (String) -> Bool = { ClipboardCopy.write($0) }) -> Bool {
        guard let text, !text.isEmpty else {
            OperationFeedback.info(missing ?? failureMessage, in: view, kind: .err)
            return false
        }
        let copied = write(text)
        OperationFeedback.info(copied ? success : failureMessage, in: view, kind: copied ? .info : .err)
        return copied
    }
}

/// The button owns its controller through onTap; the controller holds the button
/// weakly, and pending resets cannot keep a dismissed sheet or secret alive.
final class CopyButtonFeedback {
    private weak var button: HBtn?
    private let value: () -> String?
    private let write: (String) -> Bool
    private let failure: () -> Void
    let duration: TimeInterval
    private let idleTitle: String
    private var revision: UInt64 = 0
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void

    init(button: HBtn, duration: TimeInterval, idleTitle: String = L("复制"), value: @escaping () -> String?,
         write: @escaping (String) -> Bool = { ClipboardCopy.write($0) },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, action in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
         }, failure: @escaping () -> Void) {
        self.button = button; self.duration = duration; self.idleTitle = idleTitle; self.value = value
        self.write = write; self.schedule = schedule; self.failure = failure
        button.onTap = { [self] in perform() }
    }
    @discardableResult
    func perform() -> Bool {
        reset()
        guard let text = value(), !text.isEmpty, write(text) else { failure(); return false }
        button?.titleText = L("已复制 ✓")
        let current = revision
        schedule(duration) { [weak self] in
            guard let self, self.revision == current else { return }
            self.reset()
        }
        return true
    }
    func reset() { revision &+= 1; button?.titleText = idleTitle }

    static func button(id: String, height: CGFloat = 27) -> HBtn {
        let button = HBtn(L("复制"), style: .gray, sm: true)
        button.usesMeasuredContent = true
        let textWidth = [L("复制"), L("已复制 ✓")].map {
            ceil(($0 as NSString).size(withAttributes: [.font: button.contentFont]).width)
        }.max() ?? 0
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: textWidth + 20).isActive = true
        button.heightAnchor.constraint(equalToConstant: height).isActive = true
        button.setAccessibilityIdentifier(id)
        return button
    }
}
