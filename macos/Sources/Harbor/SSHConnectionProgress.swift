import AppKit
import HarborKit

/// One node per real Core stage. Advancing an event completes earlier stages;
/// another hop can start its own resolution/handshake using the same indices.
final class SSHConnectionProgress: NSView {
    static let titles = [L("解析"), "TCP", L("密钥交换"), L("认证"), "shell"]
    private(set) var current: Int?
    private(set) var failed = false
    private(set) var nodes: [NSView] = []
    private(set) var bars: [NSView] = []
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("conn-progress")
        for (index, title) in Self.titles.enumerated() {
            let node = NSView()
            node.wantsLayer = true; node.layer?.cornerRadius = 11
            node.setAccessibilityIdentifier("stage-\(index)")
            node.setAccessibilityElement(true); node.setAccessibilityRole(.image)
            node.setAccessibilityLabel(title); node.toolTip = title
            node.layer?.hbBgResolver = { [weak self] in
                (self?.current.map { index <= $0 } == true ? Theme.blue.color : Theme.RGBA(0xcfd6de).color).cgColor
            }
            let glyph = NSImageView(image: hbIcon(
                ["search", "link", "shield", "user", "terminal"][index], size: 11, tint: .white))
            node.addSubview(glyph)
            addSubview(node); nodes.append(node)
            if index > 0 {
                let bar = NSView(); bar.wantsLayer = true
                bar.setAccessibilityIdentifier("stage-bar-\(index - 1)")
                bar.layer?.hbBgResolver = { [weak self] in
                    (self?.current.map { index - 1 < $0 } == true ? Theme.blue.color : Theme.RGBA(0xcfd6de).color).cgColor
                }
                addSubview(bar); bars.append(bar)
            }
        }
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    func advance(to index: Int) {
        guard Self.titles.indices.contains(index) else { return }
        current = index; failed = false
        refresh()
    }
    func stop() { failed = true; refresh() }

    private func refresh() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, node) in nodes.enumerated() {
            let reached = current.map { i <= $0 } ?? false
            node.layer?.backgroundColor = (reached ? Theme.blue.color : Theme.RGBA(0xcfd6de).color).cgColor
            node.layer?.removeAnimation(forKey: "current-stage")
            if current == i && !failed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = [1, 0.45, 1]; pulse.keyTimes = [0, 0.5, 1]
                pulse.duration = 1; pulse.repeatCount = .infinity
                pulse.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
                node.layer?.add(pulse, forKey: "current-stage")
            }
            node.setAccessibilityValue(reached ? (current == i ? (failed ? L("连接失败") : L("连接中")) : L("已完成")) : L("等待"))
        }
        for (i, bar) in bars.enumerated() {
            bar.layer?.backgroundColor = (current.map { i < $0 } == true ? Theme.blue.color : Theme.RGBA(0xcfd6de).color).cgColor
        }
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        let gap = max(0, (bounds.width - CGFloat(nodes.count) * 22) / CGFloat(bars.count))
        for (i, node) in nodes.enumerated() {
            node.frame = NSRect(x: CGFloat(i) * (22 + gap), y: 0, width: 22, height: 22)
            node.subviews.first?.frame = NSRect(x: 5.5, y: 5.5, width: 11, height: 11)
            if i < bars.count { bars[i].frame = NSRect(x: node.frame.maxX, y: 9.5, width: gap, height: 3) }
        }
    }
}

/// The whole connecting page scrolls, including failure/retry controls. A hidden
/// log has no layout extent; output height is measured at the available width.
final class SSHConnectionPage: NSScrollView {
    let content = FlippedView()
    let header = NSView()
    let progress = SSHConnectionProgress()
    let logCard = NSView()
    let logLabel = NSTextField(wrappingLabelWithString: "")
    let actions = NSView()
    private(set) var errorCard: NSView?
    private var errorWidth: NSLayoutConstraint?
    private var lines = NSMutableAttributedString()

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("conn-scroll")
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"
        documentView = content
        header.frame = NSRect(x: 0, y: 40, width: 430, height: 38)
        actions.frame = NSRect(x: 0, y: 132, width: 430, height: 32)
        [header, progress, logCard, actions].forEach { content.addSubview($0) }
        logCard.wantsLayer = true; logCard.layer?.hbBg = "subtle"; logCard.layer?.cornerRadius = 10
        logCard.setAccessibilityIdentifier("conn-log-card")
        actions.setAccessibilityIdentifier("conn-actions")
        header.setAccessibilityIdentifier("conn-header")
        logLabel.font = .systemFont(ofSize: 13); logLabel.hbText = "text"
        logLabel.setAccessibilityIdentifier("stage-log")
        logCard.addSubview(logLabel)
    }
    required init?(coder: NSCoder) { nil }

    func append(_ line: String, error: Bool) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 26; paragraph.maximumLineHeight = 26
        let text = (lines.length > 0 ? "\n" : "") + line
        lines.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: paragraph,
            .foregroundColor: error ? Theme.red.color : Theme.text.color,
        ]))
        logLabel.attributedStringValue = lines
        needsLayout = true
    }
    func setLogsHidden(_ hidden: Bool) { logCard.isHidden = hidden; needsLayout = true }
    func showError(_ card: NSView) {
        errorWidth?.isActive = false
        errorCard?.removeFromSuperview(); errorCard = card
        actions.isHidden = true
        content.addSubview(card); needsLayout = true
        let width = card.widthAnchor.constraint(equalToConstant: min(430, max(1, contentSize.width - 36)))
        width.isActive = true; errorWidth = width
    }
    override func layout() {
        super.layout()
        let width = max(1, contentSize.width)
        let column = min(430, max(1, width - 36)), x = (width - column) / 2
        header.frame = NSRect(x: x, y: 40, width: column, height: 38)
        progress.frame = NSRect(x: x, y: 92, width: column, height: 22)
        var bottom: CGFloat = 114
        if !logCard.isHidden {
            let textWidth = max(1, column - 36)
            let height = lines.length == 0 ? 0 : ceil(lines.boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            logCard.frame = NSRect(x: x, y: bottom + 30, width: column, height: height + 32)
            logLabel.frame = logLabel.frame(forAlignmentRect: NSRect(x: 18, y: 16, width: textWidth, height: height))
            bottom = logCard.frame.maxY
        }
        if let errorCard {
            // Its own constraints determine the expanded/collapsed detail height.
            errorWidth?.constant = column
            errorCard.setFrameSize(NSSize(width: column, height: errorCard.frame.height))
            errorCard.layoutSubtreeIfNeeded()
            let height = errorCard.fittingSize.height
            errorCard.frame = NSRect(x: x, y: bottom + 12, width: column, height: height)
            bottom = errorCard.frame.maxY
        } else {
            actions.frame = NSRect(x: x, y: bottom + (logCard.isHidden ? 18 : 30), width: column, height: 32)
            bottom = actions.frame.maxY
        }
        content.setFrameSize(NSSize(width: width, height: max(contentSize.height, bottom + 18)))
    }
}
