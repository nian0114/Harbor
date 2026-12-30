import AppKit
import HarborKit

/// Single-line tab notices reserve space for actions before truncating the message.
class TabNoticeBar: NSView {
    private var rowHeight: CGFloat = 27
    override var intrinsicContentSize: NSSize {
        NSSize(width:NSView.noIntrinsicMetric, height:rowHeight + 13)
    }

    enum RowStyle { case standard, crashWarning }
    func installRow(message:NSTextField, icon:NSView? = nil, trailing:[NSView], line:NSView = NSView(),
                    style:RowStyle = .standard) {
        let warning = style == .crashWarning
        let inset: CGFloat = warning ? 16 : 14
        wantsLayer = true
        message.font = .systemFont(ofSize:warning ? 12.5 : 12)
        message.lineBreakMode = .byTruncatingTail
        message.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        let row = NSStackView()
        row.spacing = warning ? 10 : 8
        row.alignment = .centerY
        if let icon { row.addArrangedSubview(icon) }
        row.addArrangedSubview(message)
        row.addArrangedSubview(NSView())
        for item in trailing {
            if let button = item as? HBtn {
                // Reserve a whole point for fractional glyph advances on 1x displays.
                button.constrainToContent(minimumWidth:warning ? ceil(button.paddedContentSize.width) : 0)
                rowHeight = max(rowHeight,button.paddedContentSize.height)
            } else {
                rowHeight = max(rowHeight,item.intrinsicContentSize.height)
            }
            row.addArrangedSubview(item)
            if warning { row.setCustomSpacing(6, after:item) }
        }
        for child in [row,line] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo:leadingAnchor,constant:inset),
            row.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-inset),
            row.centerYAnchor.constraint(equalTo:centerYAnchor,constant:-0.5),
            line.leadingAnchor.constraint(equalTo:leadingAnchor),
            line.trailingAnchor.constraint(equalTo:trailingAnchor),
            line.bottomAnchor.constraint(equalTo:bottomAnchor),
            line.heightAnchor.constraint(equalToConstant:1)
        ])
        invalidateIntrinsicContentSize()
    }

    func pin(to host:NSView, atBottom:Bool = false) {
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo:host.leadingAnchor),
            trailingAnchor.constraint(equalTo:host.trailingAnchor),
            atBottom ? bottomAnchor.constraint(equalTo:host.bottomAnchor) : topAnchor.constraint(equalTo:host.topAnchor),
            heightAnchor.constraint(equalToConstant:intrinsicContentSize.height)
        ])
    }
}
