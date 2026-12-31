import AppKit
import HarborKit

private final class MarkdownCodeText: NSTextView {
    override func scrollWheel(with event:NSEvent) {
        enclosingScrollView?.scrollWheel(with:event)
    }
}

private final class MarkdownCodeScrollView: NSScrollView {
    override func scrollWheel(with event:NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), let outer = superview?.enclosingScrollView {
            let clip = outer.contentView
            var bounds = clip.bounds
            bounds.origin.y -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : outer.verticalLineScroll)
            clip.scroll(to:clip.constrainBoundsRect(bounds).origin)
            outer.reflectScrolledClipView(clip)
        } else {
            super.scrollWheel(with:event)
        }
    }
}

/// AppKit-only reading surface. It overlays the session body, leaving the
/// terminal grid and selection untouched and never invoking a web renderer.
final class MarkdownDrawer: NSView {
    let document: MarkdownDocument
    let scroll = NSScrollView()
    private let body = VFlippedStack()
    private let mode = MarkdownModeControl()
    private let pin = MarkdownPinButton()
    private let status = NSTextField(labelWithString:"")
    private let lineCount: Int
    private(set) var pinned = false
    var onClose: (() -> Void)?
    var onPinChanged: ((Bool) -> Void)?
    init(document:MarkdownDocument,title:String,pinned:Bool = false) {
        self.pinned = pinned
        self.document = document
        lineCount = document.source.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        super.init(frame:.zero)
        wantsLayer = true
        layer?.hbBg = "card"
        let cast = NSShadow()
        cast.shadowColor = Theme.RGBA(0x08121c,0.26).color
        cast.shadowBlurRadius = 21 // CSS blur 42
        cast.shadowOffset = NSSize(width:-16,height:0)
        shadow = cast
        setAccessibilityIdentifier("markdown-drawer")
        let file = NSImageView(image:hbIcon("file",size:14,tint:Theme.dyn("blue")))
        file.setAccessibilityElement(false)
        let titleLabel = vWrappedLabel(title,font:.systemFont(ofSize:13,weight:.bold),token:"text")
        titleLabel.lineBreakMode = .byTruncatingMiddle; titleLabel.maximumNumberOfLines = 1
        titleLabel.toolTip = title
        titleLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        titleLabel.setAccessibilityIdentifier("markdown-title")
        let readOnly = NSTextField(labelWithString:L("只读"))
        readOnly.font = .systemFont(ofSize:10.5)
        readOnly.hbText = "text3"
        readOnly.setAccessibilityIdentifier("markdown-read-only")
        mode.onChange = { [weak self] in self?.selectRaw($0) }
        pin.onTap = { [weak self] in self?.togglePin() }
        let close = HBtn("",style:.ghost); close.setAccessibilityIdentifier("markdown-close")
        close.icon = "x"; close.toolTip = L("关闭 (Esc)"); close.setAccessibilityLabel(L("关闭"))
        close.sm = true
        for button in [pin,close] {
            button.widthAnchor.constraint(equalToConstant:28).isActive = true
            button.heightAnchor.constraint(equalToConstant:28).isActive = true
        }
        close.onTap = { [weak self] in self?.onClose?() }
        let titleRow = NSStackView(views:[file,titleLabel,readOnly])
        titleRow.spacing = 8
        titleRow.setHuggingPriority(.defaultLow,for:.horizontal)
        titleLabel.setContentHuggingPriority(.init(rawValue:100),for:.horizontal)
        let head = NSStackView(views:[titleRow,mode,pin,close])
        head.spacing = 10
        head.edgeInsets = .init(top:11,left:16,bottom:11,right:14)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 10
        body.edgeInsets = .init(top:18,left:20,bottom:26,right:20)
        body.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = body
        NSLayoutConstraint.activate([body.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor)])
        status.font = .systemFont(ofSize:11.5)
        status.hbText = "text3"
        status.setAccessibilityIdentifier("markdown-status")
        updateStatus()
        let copy = copyButton(L("复制原文"),source:document.source,id:"markdown-copy-source",icon:"copy")
        let foot = NSStackView(views:[status,NSView(),copy])
        foot.spacing = 8
        foot.edgeInsets = .init(top:9,left:16,bottom:9,right:16)
        for bar in [head,foot] {
            bar.wantsLayer = true
            bar.layer?.hbBg = "sidebar"
            bar.alignment = .centerY
        }
        let topRule = rule(), bottomRule = rule(), left = NSView()
        left.wantsLayer = true; left.layer?.hbBg = "line"
        let sections: [NSView] = [head,topRule,scroll,bottomRule,foot]
        for view in sections + [left] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo:leadingAnchor), left.widthAnchor.constraint(equalToConstant:1),
            left.topAnchor.constraint(equalTo:topAnchor), left.bottomAnchor.constraint(equalTo:bottomAnchor),
            head.topAnchor.constraint(equalTo:topAnchor), head.heightAnchor.constraint(equalToConstant:50),
            foot.bottomAnchor.constraint(equalTo:bottomAnchor)])
        for (index,view) in sections.enumerated() {
            view.leadingAnchor.constraint(equalTo:left.trailingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo:trailingAnchor).isActive = true
            if index > 0 { view.topAnchor.constraint(equalTo:sections[index-1].bottomAnchor).isActive = true }
        }
        rebuild()
    }
    required init?(coder:NSCoder) { nil }
    func togglePin() {
        pinned.toggle()
        updateStatus(animated:true)
        onPinChanged?(pinned)
    }
    private func updateStatus(animated:Bool = false) {
        pin.update(pinned:pinned,animated:animated)
        pin.toolTip = pinned ? L("取消置顶，点击终端时自动收起预览") : L("置顶，点击终端时保持预览展开")
        pin.setAccessibilityLabel(pinned ? L("取消置顶") : L("置顶阅读器"))
        status.stringValue = (pinned ? L("已置顶") : L("未置顶")) + " · " + String(format:L("行数 %d"),lineCount)
    }
    func selectRaw(_ enabled:Bool) { mode.showsRaw = enabled; rebuild() }

    private func rule() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.hbBg = "line-soft"
        line.heightAnchor.constraint(equalToConstant:1).isActive = true
        return line
    }

    private func copyButton(_ title:String,source:String,id:String,icon:String? = nil) -> HBtn {
        let button = HBtn(title,style:icon == nil ? .ghost : .gray,sm:true,icon:icon)
        button.setAccessibilityIdentifier(id)
        let idleWidth = button.intrinsicContentSize.width
        button.titleText = L("已复制 ✓")
        button.constrainToContent(minimumWidth:max(idleWidth,button.intrinsicContentSize.width))
        button.titleText = title
        _ = CopyButtonFeedback(button:button,duration:1.4,idleTitle:title,value:{ source }) { [weak button] in
            guard let button else { return }
            OperationFeedback.info(ClipboardCopy.failureMessage,in:button,kind:.err)
        }
        return button
    }

    private func quote(_ value: String) -> NSView {
        let box = NSView()
        box.setAccessibilityIdentifier("markdown-quote")
        box.wantsLayer = true
        box.layer?.hbBg = "accent-soft"
        box.layer?.cornerRadius = 8
        box.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        let stripe = NSView()
        stripe.wantsLayer = true
        stripe.layer?.hbBg = "blue"
        let label = MarkdownText(value,size:12.5,token:"text2")
        for view in [stripe,label] { view.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(view) }
        NSLayoutConstraint.activate([
            stripe.widthAnchor.constraint(equalToConstant:3), stripe.leadingAnchor.constraint(equalTo:box.leadingAnchor),
            stripe.topAnchor.constraint(equalTo:box.topAnchor), stripe.bottomAnchor.constraint(equalTo:box.bottomAnchor),
            label.leadingAnchor.constraint(equalTo:stripe.trailingAnchor,constant:12),
            label.trailingAnchor.constraint(equalTo:box.trailingAnchor,constant:-12),
            label.topAnchor.constraint(equalTo:box.topAnchor,constant:8),
            label.bottomAnchor.constraint(equalTo:box.bottomAnchor,constant:-8)])
        return box
    }

    private func task(_ value: String, checked: Bool) -> NSView {
        let box = NSImageView()
        box.setAccessibilityIdentifier("markdown-task")
        box.setAccessibilityElement(true)
        box.setAccessibilityLabel(checked ? L("任务已完成") : L("任务未完成"))
        box.wantsLayer = true
        box.layer?.cornerRadius = 4
        box.layer?.borderWidth = 1.5
        box.layer?.hbBorder = checked ? "green" : "line-strong"
        if checked {
            box.layer?.hbBg = "green"
            box.image = hbIcon("check",size:12,tint:.white,strokeWidth:3)
        }
        let row = NSView()
        let label = MarkdownText(value)
        for view in [box,label] { view.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(view) }
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant:14), box.heightAnchor.constraint(equalToConstant:14),
            box.leadingAnchor.constraint(equalTo:row.leadingAnchor,constant:2),
            box.centerYAnchor.constraint(equalTo:label.firstBaselineAnchor,constant:-5),
            label.leadingAnchor.constraint(equalTo:box.trailingAnchor,constant:7),
            label.trailingAnchor.constraint(equalTo:row.trailingAnchor),
            label.topAnchor.constraint(equalTo:row.topAnchor), label.bottomAnchor.constraint(equalTo:row.bottomAnchor)])
        return row
    }

    private func table(_ rows:[[String]]) -> NSGridView {
        let columns = min(12,rows.map(\.count).max() ?? 0)
        let cells = rows.prefix(128).enumerated().map { index,row in
            (0..<columns).map { column -> NSView in
                let field = MarkdownText(column < row.count ? row[column] : "",size:12,
                    weight:index == 0 ? .semibold : .regular,token:index == 0 ? "text2" : "text")
                field.translatesAutoresizingMaskIntoConstraints = false
                let cell = NSView()
                cell.wantsLayer = true
                cell.layer?.hbBg = index == 0 ? "surface-2" : "card"
                cell.addSubview(field)
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:10),
                    field.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-10),
                    field.topAnchor.constraint(equalTo:cell.topAnchor,constant:7),
                    field.bottomAnchor.constraint(lessThanOrEqualTo:cell.bottomAnchor,constant:-7)])
                return cell
            }
        }
        let grid = NSGridView(views:cells)
        grid.xPlacement = .fill; grid.yPlacement = .fill
        // The gaps expose line-soft only between rows. The outer stroke is independent.
        grid.columnSpacing = 0; grid.rowSpacing = 1
        if let header = cells.first, let first = header.first {
            for cell in header.dropFirst() { cell.widthAnchor.constraint(equalTo:first.widthAnchor).isActive = true }
        }
        grid.wantsLayer = true
        grid.layer?.hbBg = "line-soft"
        grid.layer?.borderWidth = 1; grid.layer?.hbBorder = "line"
        grid.layer?.cornerRadius = 8; grid.layer?.masksToBounds = true
        grid.setAccessibilityIdentifier("markdown-table")
        return grid
    }

    private func styleCodeBox(_ box:NSView) {
        box.wantsLayer = true
        box.layer?.hbBg = "surface-2"
        box.layer?.cornerRadius = 9; box.layer?.masksToBounds = true
        box.layer?.borderWidth = 1; box.layer?.hbBorder = "line"
    }

    private func codeBlock(language:String,source:String) -> NSView {
        let copy = copyButton(L("复制代码"),source:source,id:"markdown-copy-code")
        let title = MarkdownText(language,size:11,mono:true,token:"text3")
        title.maximumNumberOfLines = 1; title.lineBreakMode = .byTruncatingTail
        let header = NSStackView(views:[title,NSView(),copy])
        header.spacing = 8; header.alignment = .centerY
        header.edgeInsets = .init(top:5,left:10,bottom:5,right:10)
        let styled = MarkdownText(source,size:12,mono:true,lineHeight:1.55,wrap:false)
        let highlighted = NSMutableAttributedString(attributedString:styled.attributedStringValue)
        if let regex = try? NSRegularExpression(pattern:#"\b(?:func|let|var|if|else|return|class|struct|def|import|from|const|function|for|while|true|false|null|nil)\b|\b[0-9]+\b|\"[^\"\n]*\"|'[^'\n]*'"#) {
            for hit in regex.matches(in:source,range:NSRange(source.startIndex...,in:source)) {
                highlighted.addAttribute(.foregroundColor,value:Theme.dyn("blue"),range:hit.range)
            }
        }
        // Only the preformatted body scrolls sideways. Measure at its natural
        // width so long lines cannot grow the drawer or wrap at the viewport.
        let extent = highlighted.boundingRect(with:NSSize(width:CGFloat.greatestFiniteMagnitude,
            height:CGFloat.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading])
        // boundingRect omits trailing leading and empty final lines.
        let lines = source.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        let pre = NSView(frame:NSRect(x:0,y:0,width:ceil(extent.width)+30,height:ceil(CGFloat(lines)*12*1.55)+22))
        // Keep one text layout through selection and focus changes.
        let code = MarkdownCodeText(frame:pre.bounds.insetBy(dx:13,dy:11))
        code.isEditable = false
        code.isSelectable = true
        code.drawsBackground = false
        code.isVerticallyResizable = false
        code.textContainer?.lineFragmentPadding = 0
        code.textStorage?.setAttributedString(highlighted)
        code.setAccessibilityIdentifier("markdown-code")
        pre.addSubview(code)
        let horizontal = MarkdownCodeScrollView()
        horizontal.setAccessibilityIdentifier("markdown-code-scroll")
        horizontal.drawsBackground = false
        horizontal.hasHorizontalScroller = true
        horizontal.scrollerStyle = .overlay
        horizontal.autohidesScrollers = true
        horizontal.documentView = pre
        horizontal.heightAnchor.constraint(equalToConstant:pre.bounds.height).isActive = true
        let divider = rule()
        divider.setAccessibilityIdentifier("markdown-code-rule")
        let stack = NSStackView(views:[header,divider,horizontal])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 0
        for part in stack.arrangedSubviews { part.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true }
        styleCodeBox(stack)
        return stack
    }

    private func rebuild() {
        scroll.contentView.scroll(to:.zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        for view in body.arrangedSubviews { body.removeArrangedSubview(view); view.removeFromSuperview() }
        var previousMargin: CGFloat = 0
        var previousList = false
        func append(_ view:NSView,top:CGFloat = 8,bottom:CGFloat = 8,list:Bool = false) {
            if let previous = body.arrangedSubviews.last {
                body.setCustomSpacing(list && previousList ? 4 : max(previousMargin,top),after:previous)
            }
            previousMargin = bottom; previousList = list
            view.translatesAutoresizingMaskIntoConstraints = false
            body.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo:body.widthAnchor,constant:-40).isActive = true
        }
        if mode.showsRaw {
            let value = MarkdownText(document.source,size:12,mono:true,lineHeight:1.6,raw:true)
            value.setAccessibilityIdentifier("markdown-raw")
            styleCodeBox(value)
            append(value)
            return
        }
        func truncationNotice() -> NSView {
            MarkdownText(L("内容较长，请切换 Raw 查看完整原文"),size:11,token:"text3")
        }
        for block in document.blocks.prefix(1000) {
            switch block {
            case let .heading(level,value):
                switch level {
                case 1:
                    let heavy = NSFont.Weight(rawValue:(NSFont.Weight.bold.rawValue+NSFont.Weight.heavy.rawValue)/2)
                    append(MarkdownText(value,size:19,weight:heavy),top:0,bottom:8)
                    let line = rule()
                    line.setAccessibilityIdentifier("markdown-heading-rule")
                    append(line,bottom:12)
                case 2: append(MarkdownText(value,size:15,weight:.bold),top:18,bottom:8)
                default: append(MarkdownText(value,size:13.5,weight:.bold,token:"text2"),top:14,bottom:6)
                }
            case let .paragraph(value): append(MarkdownText(value))
            case let .quote(value): append(quote(value),top:10,bottom:10)
            case let .task(checked,value): append(task(value,checked:checked),bottom:10,list:true)
            case let .list(value): append(MarkdownText(value),bottom:10,list:true)
            case .rule: append(rule())
            case let .table(rows):
                append(table(rows),top:11,bottom:11)
                if rows.count > 128 || rows.contains(where:{ $0.count > 12 }) { append(truncationNotice()) }
            case let .code(language,source): append(codeBlock(language:language,source:source),top:11,bottom:11)
            }
        }
        if document.blocks.count > 1000 { append(truncationNotice()) }
    }
}
