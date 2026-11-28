import AppKit
import HarborKit

/// Fixed-layout forwarding cells share geometry between the header and every
/// row. Text may truncate without imposing its natural width on the window.
final class ForwardTableRow: NSView {
    // Keep all three native actions: 38 switch + two 26 targets + two 4 gaps,
    // with the same 14pt cell padding as the other columns.
    static let actionWidth: CGFloat = 126
    private(set) var cells: [NSView] = []
    private(set) var contents: [NSView] = []
    let isHeader: Bool
    var isLast = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(contents: [NSView] = [], isHeader: Bool = false) {
        self.isHeader = isHeader
        super.init(frame: .zero)
        wantsLayer = true
        if isHeader { layer?.hbBg = "tableHead" }
        heightAnchor.constraint(equalToConstant: isHeader ? 37 : 48).isActive = true
        setContents(contents)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setContents(_ views: [NSView]) {
        cells.forEach { $0.removeFromSuperview() }
        contents = views
        cells = views.map { content in
            let cell = NSView()
            cell.wantsLayer = true; cell.layer?.masksToBounds = true
            cell.addSubview(content); addSubview(cell)
            return cell
        }
        needsLayout = true
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize); needsLayout = true
    }
    override func layout() {
        super.layout()
        guard cells.count == 7 else { return }
        let action = min(Self.actionWidth, bounds.width)
        let width = max(0, bounds.width-action)/6
        for (index, cell) in cells.enumerated() {
            let cellWidth = index == 6 ? action : width
            cell.frame = NSRect(x: CGFloat(index)*width, y: 0, width: cellWidth, height: bounds.height)
            let content = contents[index], available = max(0, cellWidth-28)
            if let text = content as? NSTextField, !(text is HostTagLabel) {
                let height = ceil(text.intrinsicContentSize.height)
                let alignment = NSRect(x: 14, y: (bounds.height-height)/2, width: available, height: height)
                text.frame = text.frame(forAlignmentRect: alignment)
                text.toolTip = text.stringValue
            } else {
                let fitting = content.fittingSize
                let height = min(bounds.height, max(0, fitting.height))
                content.frame = NSRect(x: 14, y: (bounds.height-height)/2,
                                       width: min(available, max(0, fitting.width)), height: height)
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHeader || !isLast else { return }
        (isHeader ? Theme.line : Theme.rowLine).color.setFill()
        NSRect(x: 0, y: bounds.maxY-1, width: bounds.width, height: 1).fill()
    }
}
