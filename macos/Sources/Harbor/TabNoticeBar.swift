import AppKit
import HarborKit

/// Single-line tab notices reserve space for actions before truncating the message.
class TabNoticeBar: NSView {
    private var rowHeight: CGFloat = 27
    override var intrinsicContentSize: NSSize {
        NSSize(width:NSView.noIntrinsicMetric, height:rowHeight + 13)
    }

    func installRow(message:NSTextField, icon:NSImageView? = nil, trailing:[NSView], line:NSView = NSView()) {
        wantsLayer = true
        message.font = .systemFont(ofSize:12)
        message.lineBreakMode = .byTruncatingTail
        message.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        let row = NSStackView()
        row.spacing = 8
        row.alignment = .centerY
        if let icon { row.addArrangedSubview(icon) }
        row.addArrangedSubview(message)
        row.addArrangedSubview(NSView())
        for item in trailing {
            if let button = item as? HBtn {
                button.constrainToContent()
                rowHeight = max(rowHeight,button.paddedContentSize.height)
            } else {
                rowHeight = max(rowHeight,item.intrinsicContentSize.height)
            }
            row.addArrangedSubview(item)
        }
        for child in [row,line] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo:leadingAnchor,constant:14),
            row.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-14),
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
