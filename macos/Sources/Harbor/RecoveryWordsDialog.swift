import AppKit
import HarborKit

/// Uses real account words; confirmation is deliberately stronger than the demo.
final class RecoveryWordsDialog {
    let modal = HModal(title: L("恢复码"), width: ModalLayout.width)
    let wordBox = RecoveryWordBox()
    let feedback = vWrappedLabel("", font: .systemFont(ofSize: 12), token: "text2", lineHeight: 18)
    private(set) var words: [String]
    private(set) var positions: [Int] = []
    private(set) var entries: [NSTextField] = []
    private(set) var confirmed = false
    private let copy: (String) -> Bool
    private var completion: (() -> Void)?

    init(words: [String], copy: @escaping (String) -> Bool = {
        ClipboardCopy.write($0)
    }) {
        self.words = words; self.copy = copy
        modal.permitsDismissal = { [weak self] _ in
            guard let self else { return true }
            if self.confirmed { return true }
            self.feedback.hbText = "text2"
            self.feedback.stringValue = L("请先离线保存恢复码，并完成三词确认。")
            return false
        }
        modal.addBody(vHintBox(L("忘记密码时，恢复码是找回保险库的唯一途径（服务端零知识，无法帮你重置）。请离线抄写保存。")))
        wordBox.setWords(words); modal.addBody(wordBox)
        feedback.setAccessibilityIdentifier("recovery-feedback")
        modal.addBody(feedback)
        modal.addFootBtn(L("复制"), id: "recovery-copy") { [weak self] in self?.copyWords() }
        let next = modal.addFootBtn(L("我已保存"), style: .primary, accept: true, id: "recovery-saved") { [weak self] in self?.beginConfirmation() }
        // Only account responses with exactly 24 words can reach the challenge.
        next.isEnabled = words.count == 24
        if words.count != 24 { feedback.stringValue = L("恢复码格式无效，请勿关闭账号恢复流程。") }
    }
    func present(in window: NSWindow, completion: @escaping () -> Void) {
        self.completion = completion
        // The sheet must outlive its originating page until its unique words are confirmed.
        // HModal clears this callback on dismissal, breaking the temporary ownership cycle.
        modal.present(kind: "recovery-words", in: window) { [self] _ in
            self.wipe()
            let done = self.completion; self.completion = nil; done?()
        }
    }
    func copyWords() {
        guard !words.isEmpty else { return }
        let ok = copy(words.joined(separator: " "))
        feedback.hbText = ok ? "green" : "red"
        feedback.stringValue = ok ? L("恢复码已复制到剪贴板，请离线妥善保存。") : L("复制失败，请离线抄写恢复码。")
    }
    func beginConfirmation() {
        guard words.count == 24, positions.isEmpty else { return }
        positions = Array(words.indices.shuffled().prefix(3))
        wordBox.setWords([]); wordBox.isHidden = true
        let column = VFlippedStack(); column.orientation = .vertical; column.alignment = .leading; column.spacing = 10
        column.addArrangedSubview(vPanelSubtitle(L("请按编号填写对应的词，确认你已正确抄写。")))
        for position in positions {
            let field = NSTextField()
            let box = formField(field)
            field.setAccessibilityIdentifier("recovery-word-\(position+1)")
            field.setAccessibilityLabel(String(format: L("第 %d 个词"), position+1))
            let row = NSStackView(views: [vLabel(String(format: L("第 %d 个词"), position+1)), box])
            row.orientation = .horizontal; row.spacing = 8
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            entries.append(field)
        }
        modal.addBody(column)
        feedback.stringValue = ""
        for view in modal.foot.arrangedSubviews { modal.foot.removeArrangedSubview(view); view.removeFromSuperview() }
        modal.foot.addArrangedSubview(NSView())
        modal.addFootBtn(L("确认"), style: .primary, accept: true, id: "recovery-confirm") { [weak self] in self?.check() }
        (modal.window as? ModalWindow)?.refit()
        modal.window?.makeFirstResponder(entries.first)
    }
    func check() {
        guard positions.count == 3, entries.count == 3 else { return }
        guard zip(entries, positions).allSatisfy({ field, index in
            field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == words[index].lowercased()
        }) else {
            feedback.hbText = "red"; feedback.stringValue = L("词不匹配，请核对恢复码")
            return
        }
        confirmed = true
        modal.dismiss(true)
    }
    func wipe() {
        // Drop UI references, without claiming secure zeroization of Swift strings.
        words.removeAll(); positions.removeAll()
        entries.forEach { $0.stringValue = "" }; entries.removeAll()
        wordBox.setWords([]); feedback.stringValue = ""
        modal.permitsDismissal = nil
    }
}

final class RecoveryWordBox: NSView {
    let label = vWrappedLabel(" ", font: NSFont(name: "Menlo", size: 12.5) ?? .monospacedSystemFont(ofSize: 12.5, weight: .regular), token: "text2", lineHeight: 25, alignment: .center)
    private var textAttributes: [NSAttributedString.Key: Any] = [:]
    override init(frame: NSRect) {
        super.init(frame: frame)
        textAttributes = label.attributedStringValue.attributes(at: 0, effectiveRange: nil)
        // Center Menlo's normal15px strut in the25px CSS line box. Keeping
        // this in native text attributes also preserves selectable text.
        textAttributes[.baselineOffset] = 5
        label.usesGrayscaleText = true
        wantsLayer = true; layer?.cornerRadius = 9; layer?.hbBg = "subtle"
        layer?.borderWidth = 1; layer?.hbBorder = "line"
        label.isSelectable = true; label.setAccessibilityIdentifier("recovery-words")
        label.translatesAutoresizingMaskIntoConstraints = false; addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13),
        ])
    }
    required init?(coder: NSCoder) { nil }
    func setWords(_ words: [String]) {
        let text = stride(from: 0, to: words.count, by: 6).map {
            words[$0..<min($0+6, words.count)].joined(separator: " ")
        }.joined(separator: "\n")
        label.attributedStringValue = NSAttributedString(string: text, attributes: textAttributes)
    }
}
