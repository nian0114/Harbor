import AppKit
import HarborKit

/// Content-sized protocol logs; the whole pane scrolls so retry/close remain
/// reachable with long diagnostics and in short windows.
final class SftpConnectionPage: NSScrollView {
    let content = FlippedView()
    let header = NSView()
    let actions = NSView()
    let logCard = NSView()
    private(set) var lines: [String] = []
    private static let lineHeight: CGFloat = 22.8
    private var rows: [(NSImageView, NSTextField)] = []
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"
        documentView = content
        for part in [header, logCard, actions] { content.addSubview(part) }
        logCard.wantsLayer = true; logCard.layer?.cornerRadius = 10; logCard.layer?.hbBg = "subtle"
        logCard.layer?.borderWidth = 1; logCard.layer?.hbBorder = "line"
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
                                            tint: Theme.dyn(error ? "red" : "text3")))
        icon.wantsLayer = true
        icon.layer?.hbBgResolver = { [weak icon] in icon?.needsDisplay = true; return NSColor.clear.cgColor }
        let label = NSTextField(wrappingLabelWithString: text)
        let font = NSFont.systemFont(ofSize: 12)
        label.font = font
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Self.lineHeight; paragraph.maximumLineHeight = Self.lineHeight
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: font, .paragraphStyle: paragraph,
        ])
        label.hbText = error ? "red" : "text"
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
        layoutPage()
        // An autohiding legacy scroller can change the clip width after the document grows.
        if content.frame.width != max(1,contentSize.width) { layoutPage() }
    }
    private func layoutPage() {
        // Only the action row is capped. The log wraps at the pane edges.
        let width = max(1, contentSize.width), column = min(430, width), x = (width - column) / 2
        header.frame = NSRect(x: 0, y: 0, width: width, height: 42)
        var bottom = header.frame.maxY
        if !logCard.isHidden {
            // Include the 1pt border outside the 14 × 16 content padding.
            let insetX: CGFloat = 17, insetY: CGFloat = 15
            let textX = insetX + 13 + 7, textWidth = max(1, width - textX - insetX)
            var y = insetY
            for (icon, label) in rows {
                let measured = label.attributedStringValue.boundingRect(
                    with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]).height
                let height = max(1, (measured / Self.lineHeight).rounded()) * Self.lineHeight
                label.frame = label.frame(forAlignmentRect: NSRect(x: textX, y: y, width: textWidth, height: height))
                icon.frame = NSRect(x: insetX, y: y + (height - 13) / 2, width: 13, height: 13)
                y += height
            }
            let height = y + insetY
            for (icon, label) in rows {
                icon.frame.origin.y = height - icon.frame.maxY
                label.frame.origin.y = height - label.frame.maxY
            }
            logCard.frame = NSRect(x: 0, y: bottom + 26, width: width, height: height)
            bottom = logCard.frame.maxY
        }
        let actionHeight = actions.subviews.compactMap { ($0 as? HBtn)?.paddedContentSize.height }.max() ?? 32
        actions.frame = NSRect(x: x, y: bottom + 18, width: column, height: actionHeight)
        content.setFrameSize(NSSize(width: width, height: max(contentSize.height, actions.frame.maxY + 18)))
    }
}
