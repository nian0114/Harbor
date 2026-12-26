import AppKit
import HarborKit

/// Keep the native field's text and accessibility while sharing line breaks
/// and baselines with the other Vault headers.
final class ForwardHeaderLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }
    override func draw(_ dirtyRect: NSRect) {
        TableHeaderTypography.layout(stringValue, width: bounds.width, color: textColor)
            .draw(in: bounds, flipped: isFlipped)
    }
}

/// Fixed-layout forwarding cells share geometry between the header and every
/// row. Text may truncate without imposing its natural width on the window.
final class ForwardTableRow: NSView {
    // Keep all three native actions: 38 switch + two 26 targets + two 6 gaps,
    // with the same 14pt cell padding as the other columns.
    static let actionWidth: CGFloat = 130
    static func columnWidths(_ width:CGFloat) -> [CGFloat] {
        let width = max(0,width), action = min(actionWidth,width)
        let fixed = min(182,max(0,width-action))
        var leading:[CGFloat] = [82,width*0.20,width*0.22,max(76,width-394-width*0.42)]
        let available = max(0,width-action-fixed), total = leading.reduce(0,+)
        if total > 0 { leading = leading.map { $0*available/total } }
        return leading + [fixed*88/182,fixed*94/182,action]
    }
    private(set) var cells: [NSView] = []
    private(set) var contents: [NSView] = []
    let isHeader: Bool
    private lazy var rowHeight = heightAnchor.constraint(equalToConstant: 48)
    var isLast = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(contents: [NSView] = [], isHeader: Bool = false) {
        self.isHeader = isHeader
        super.init(frame: .zero)
        wantsLayer = true
        if isHeader { layer?.hbBg = "tableHead" }
        rowHeight.isActive = true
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
        let widths = Self.columnWidths(bounds.width)
        var tallest: CGFloat = 0
        var x:CGFloat = 0
        for (index, cell) in cells.enumerated() {
            let cellWidth = widths[index]
            cell.layer?.masksToBounds = index != 6
            cell.frame = NSRect(x: x, y: 0, width: cellWidth, height: bounds.height)
            x += cellWidth
            let content = contents[index], available = max(0, cellWidth-28)
            if let text = content as? NSTextField, !(text is HostTagLabel) {
                let height = isHeader
                    ? TableHeaderTypography.layout(text.stringValue, width: available).size.height
                    : ceil(text.intrinsicContentSize.height)
                tallest = max(tallest, height)
                let alignment = NSRect(x: 14, y: (bounds.height-height)/2, width: available, height: height)
                text.frame = text.frame(forAlignmentRect: alignment)
                text.toolTip = text.stringValue
            } else {
                let fitting = content.fittingSize
                let height = min(bounds.height, max(0, fitting.height))
                content.frame = NSRect(x: index == 6 ? max(0,cellWidth-14-fitting.width) : 14, y: (bounds.height-height)/2,
                                       width: min(available, max(0, fitting.width)), height: height)
            }
        }
        // Match Vault's 11pt vertical padding and half-point border allocation.
        let headerHeight = tallest + 22.5
        if isHeader, bounds.width > 0, rowHeight.constant != headerHeight {
            rowHeight.constant = headerHeight
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHeader || !isLast else { return }
        (isHeader ? Theme.line : Theme.rowLine).color.setFill()
        NSRect(x: 0, y: bounds.maxY-1, width: bounds.width, height: 1).fill()
    }
}
