import AppKit
import HarborKit

private func scheduleCopyFeedbackReset(_ delay: TimeInterval, _ action: @escaping () -> Void) {
    // This is a visible deadline, not background work: dispatch-after can
    // coalesce it well past the label's 1.4s/1.5s lifetime. Common runloop
    // modes also keep the reset eligible during AppKit menu tracking.
    let timer = Timer(timeInterval: delay, repeats: false) { _ in action() }
    timer.tolerance = 0
    RunLoop.main.add(timer, forMode: .common)
}

enum ClipboardCopy {
    static var failureMessage: String { L("复制失败，请手动选择复制") }
#if DEBUG
    private(set) static var devCapturePasteboard: NSPasteboard?
    static func beginDevCapture() {
        endDevCapture()
        devCapturePasteboard = NSPasteboard(name: .init("HarborCaptureCopy-" + UUID().uuidString))
    }
    static func endDevCapture() {
        devCapturePasteboard?.releaseGlobally()
        devCapturePasteboard = nil
    }
#endif
    static func write(_ text: String, to pasteboard: NSPasteboard? = nil) -> Bool {
        guard !text.isEmpty else { return false }
        let destination: NSPasteboard
#if DEBUG
        destination = pasteboard ?? devCapturePasteboard ?? .general
#else
        destination = pasteboard ?? .general
#endif
        destination.clearContents()
        return destination.setString(text, forType: .string)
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

/// Compact copy actions keep their hit area while acknowledging a real write.
/// As with text buttons, the latest successful click owns the expiry timer.
final class IconCopyFeedback {
    private weak var button: VIconBtn?
    private let value: () -> String?
    private let write: (String) -> Bool
    private let failure: () -> Void
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let idleLabel: String
    private var revision: UInt64 = 0

    init(button: VIconBtn, value: @escaping () -> String?,
         write: @escaping (String) -> Bool = { ClipboardCopy.write($0) },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = scheduleCopyFeedbackReset,
         failure: @escaping () -> Void) {
        self.button = button; self.value = value; self.write = write
        self.failure = failure; self.schedule = schedule
        idleLabel = button.toolTip ?? L("复制指纹")
        button.setAccessibilityLabel(idleLabel)
        button.onTap = { [self] in perform() }
    }
    @discardableResult
    func perform() -> Bool {
        reset()
        guard let text = value(), !text.isEmpty, write(text) else { failure(); return false }
        button?.showsCopySuccess = true
        button?.toolTip = L("已复制 ✓")
        button?.setAccessibilityLabel(L("已复制 ✓"))
        let current = revision
        schedule(1.4) { [weak self] in
            guard let self, self.revision == current else { return }
            self.reset()
        }
        return true
    }
    private func reset() {
        revision &+= 1
        button?.showsCopySuccess = false
        button?.toolTip = idleLabel
        button?.setAccessibilityLabel(idleLabel)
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
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = scheduleCopyFeedbackReset,
         failure: @escaping () -> Void) {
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
