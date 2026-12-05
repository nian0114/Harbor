import AppKit
import HarborKit

/// Content-sized protocol logs; the whole pane scrolls so retry/close remain
/// reachable with long diagnostics and in short windows.
final class SftpConnectionPage: NSScrollView {
    let content = FlippedView()
    let header = NSView(frame: NSRect(x: 0, y: 40, width: 430, height: 38))
    let actions = NSView(frame: NSRect(x: 0, y: 96, width: 430, height: 32))
    let logCard = NSView()
    private(set) var lines: [String] = []
    private var rows: [(NSImageView, NSTextField)] = []
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"
        documentView = content
        for part in [header, logCard, actions] { content.addSubview(part) }
        logCard.wantsLayer = true; logCard.layer?.cornerRadius = 10; logCard.layer?.hbBg = "subtle"
        reset()
    }
    required init?(coder: NSCoder) { nil }
    func reset() {
        lines = []; logCard.subviews.forEach { $0.removeFromSuperview() }; rows = []
        addRow(L("正在建立 SFTP 会话…"), error: false, waiting: true)
        logCard.isHidden = false; needsLayout = true
        contentView.scroll(to: .zero)
        animateLogEntrance()
    }
    func append(_ text: String, error: Bool) {
        if lines.isEmpty { logCard.subviews.forEach { $0.removeFromSuperview() }; rows = [] }
        lines.append(text); addRow(text, error: error)
        // The prototype replaces its pending panel for each protocol line.
        // Replay only the log presentation while retaining native diagnostics.
        animateLogEntrance()
    }
    private func addRow(_ text: String, error: Bool, waiting: Bool = false) {
        let icon = NSImageView(image: hbIcon(error ? "x" : waiting ? "info" : "user", size: 13,
                                            tint: error ? Theme.red.color : Theme.text2.color))
        let label = NSTextField(wrappingLabelWithString: text)
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = 26; paragraph.maximumLineHeight = 26
        label.font = .systemFont(ofSize: 13); label.hbText = error ? "red" : "text"
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .paragraphStyle: paragraph,
            .foregroundColor: error ? Theme.red.color : Theme.text.color,
        ])
        logCard.addSubview(icon); logCard.addSubview(label); rows.append((icon, label)); needsLayout = true
    }
    func setLogsHidden(_ hidden: Bool) {
        let wasHidden = logCard.isHidden
        logCard.isHidden = hidden; needsLayout = true
        if hidden { ViewEntrance.cancel(in: logCard) }
        else if wasHidden { animateLogEntrance() }
    }
    func animateLogEntrance() {
        ViewEntrance.show(logCard, duration: 0.32, offset: 8,
                          timingFunction: CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1))
    }
    override func viewDidUnhide() { super.viewDidUnhide(); animateLogEntrance() }
    override func viewDidHide() { super.viewDidHide(); ViewEntrance.cancel(in: logCard) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { ViewEntrance.cancel(in: logCard) }
        else { animateLogEntrance() }
    }
    override func layout() {
        super.layout()
        let width = max(1, contentSize.width), column = min(430, max(1, width - 28)), x = (width - column) / 2
        header.frame = NSRect(x: x, y: 40, width: column, height: 38)
        var bottom: CGFloat = 78
        if !logCard.isHidden {
            var y: CGFloat = 16
            for (icon, label) in rows {
                let textWidth = max(1, column - 36 - 19)
                let height = max(26, ceil(label.attributedStringValue.boundingRect(
                    with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]).height))
                // logCard uses unflipped coordinates. Place after its height is known below.
                label.frame = label.frame(forAlignmentRect: NSRect(x: 37, y: y, width: textWidth, height: height))
                icon.frame = NSRect(x: 18, y: y + 6.5, width: 13, height: 13)
                y += height
            }
            let height = y + 16
            for (icon, label) in rows {
                icon.frame.origin.y = height - icon.frame.maxY
                label.frame.origin.y = height - label.frame.maxY
            }
            logCard.frame = NSRect(x: x, y: 108, width: column, height: height)
            bottom = logCard.frame.maxY
        }
        let actionHeight = actions.subviews.compactMap { ($0 as? HBtn)?.paddedContentSize.height }.max() ?? 32
        actions.frame = NSRect(x: x, y: bottom + (logCard.isHidden ? 18 : 30), width: column, height: actionHeight)
        content.setFrameSize(NSSize(width: width, height: max(contentSize.height, actions.frame.maxY + 18)))
    }
}
