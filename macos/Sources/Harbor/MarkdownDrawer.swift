import AppKit
import HarborKit

/// AppKit-only reading surface. It overlays the session body, leaving the
/// terminal grid and selection untouched and never invoking a web renderer.
final class MarkdownDrawer: NSView {
    let document: MarkdownDocument
    let scroll = NSScrollView()
    private let body = VFlippedStack()
    private let raw = NSSegmentedControl(labels:[L("渲染视图"),L("Raw 原文")],trackingMode:.selectOne,target:nil,action:nil)
    private let pin = HBtn("",style:.ghost)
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
        wantsLayer = true; layer?.hbBg = "content"; layer?.borderWidth = 1; layer?.hbBorder = "line"
        setAccessibilityIdentifier("markdown-drawer")
        let titleLabel = vWrappedLabel(title,font:.systemFont(ofSize:13,weight:.semibold),token:"text")
        titleLabel.lineBreakMode = .byTruncatingMiddle; titleLabel.maximumNumberOfLines = 1
        titleLabel.toolTip = title
        titleLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        titleLabel.setAccessibilityIdentifier("markdown-title")
        let readOnly = NSTextField(labelWithString:L("只读"))
        readOnly.font = .systemFont(ofSize:11)
        readOnly.hbText = "text2"
        readOnly.setAccessibilityIdentifier("markdown-read-only")
        raw.selectedSegment = 0; raw.target = self; raw.action = #selector(modeChanged)
        raw.setAccessibilityIdentifier("markdown-mode")
        pin.setAccessibilityIdentifier("markdown-pin"); pin.onTap = { [weak self] in self?.togglePin() }
        pin.icon = "pin"
        let close = HBtn("",style:.ghost); close.setAccessibilityIdentifier("markdown-close")
        close.icon = "x"; close.toolTip = L("关闭 (Esc)"); close.setAccessibilityLabel(L("关闭"))
        for button in [pin,close] {
            button.sm = true
            button.widthAnchor.constraint(equalToConstant:28).isActive = true
            button.heightAnchor.constraint(equalToConstant:28).isActive = true
        }
        close.onTap = { [weak self] in self?.onClose?() }
        let head = NSStackView(views:[titleLabel,readOnly,NSView(),raw,pin,close]); head.spacing = 6
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        body.orientation = .vertical; body.alignment = .leading; body.spacing = 10
        body.edgeInsets = .init(top:18,left:20,bottom:26,right:20)
        body.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = body
        NSLayoutConstraint.activate([body.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor)])
        status.font = .systemFont(ofSize:11)
        status.hbText = "text2"
        status.setAccessibilityIdentifier("markdown-status")
        updateStatus()
        let copy = HBtn(L("复制原文"),style:.gray)
        copy.icon = "copy"
        copy.setAccessibilityIdentifier("markdown-copy-source")
        copy.onTap = { [source=document.source] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(source,forType:.string)
        }
        let foot = NSStackView(views:[status,NSView(),copy])
        [head,scroll,foot].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        NSLayoutConstraint.activate([
            head.leadingAnchor.constraint(equalTo:leadingAnchor,constant:14),head.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-14),
            head.topAnchor.constraint(equalTo:topAnchor,constant:12),head.heightAnchor.constraint(equalToConstant:30),
            scroll.leadingAnchor.constraint(equalTo:leadingAnchor),scroll.trailingAnchor.constraint(equalTo:trailingAnchor),
            scroll.topAnchor.constraint(equalTo:head.bottomAnchor,constant:10),scroll.bottomAnchor.constraint(equalTo:foot.topAnchor,constant:-8),
            foot.leadingAnchor.constraint(equalTo:head.leadingAnchor),foot.trailingAnchor.constraint(equalTo:head.trailingAnchor),
            foot.heightAnchor.constraint(equalToConstant:30),foot.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-8)])
        rebuild()
    }
    required init?(coder:NSCoder) { nil }
    func togglePin() {
        pinned.toggle()
        updateStatus()
        onPinChanged?(pinned)
    }
    private func updateStatus() {
        pin.style = pinned ? .primary : .ghost
        pin.toolTip = pinned ? L("取消置顶，点击终端时自动收起预览") : L("置顶，点击终端时保持预览展开")
        pin.setAccessibilityLabel(pinned ? L("取消置顶") : L("置顶阅读器"))
        pin.setAccessibilityValue(pinned ? "1" : "0")
        status.stringValue = (pinned ? L("已置顶") : L("未置顶")) + " · " + String(format:L("行数 %d"),lineCount)
    }
    @objc private func modeChanged() { rebuild() }
    func selectRaw(_ enabled:Bool) { raw.selectedSegment = enabled ? 1 : 0; rebuild() }
    private func text(_ value:String,size:CGFloat = 13,bold:Bool = false,mono:Bool = false,token:String = "text",inline:Bool = true) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString:"")
        field.isSelectable = true; field.maximumNumberOfLines = 0
        field.font = mono ? .monospacedSystemFont(ofSize:size,weight:.regular) : .systemFont(ofSize:size,weight:bold ? .semibold : .regular)
        field.hbText = token
        if inline,!mono,let parsed = try? AttributedString(markdown:value,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace)) {
            let attributed = NSMutableAttributedString(attributedString:NSAttributedString(parsed))
            attributed.addAttributes([.font:field.font!,.foregroundColor:Theme.dyn(token)],range:NSRange(location:0,length:attributed.length))
            var offset = 0
            for run in parsed.runs {
                let length = String(parsed[run.range].characters).utf16.count
                let range = NSRange(location:offset,length:length); offset += length
                guard let intent = run.inlinePresentationIntent else { continue }
                var font = intent.contains(.code) ? NSFont.monospacedSystemFont(ofSize:size-1,weight:.regular) : NSFont.systemFont(ofSize:size,weight:intent.contains(.stronglyEmphasized) || bold ? .semibold : .regular)
                if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font,toHaveTrait:.italicFontMask) }
                attributed.addAttribute(.font,value:font,range:range)
            }
            // URLs in untrusted text are inert unless explicitly web links.
            attributed.enumerateAttribute(.link,in:NSRange(location:0,length:attributed.length)) { link,range,_ in
                let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
                if !["http","https"].contains(url?.scheme?.lowercased() ?? "") { attributed.removeAttribute(.link,range:range) }
            }
            field.attributedStringValue = attributed
        } else { field.stringValue = value }
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return field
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
        let label = text(value,size:12.5,token:"text2")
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
        let label = text(value)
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

    private func append(_ view:NSView) {
        body.addArrangedSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo:body.widthAnchor,constant:-40).isActive = true
    }
    private func rebuild() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        for view in body.arrangedSubviews { body.removeArrangedSubview(view); view.removeFromSuperview() }
        if raw.selectedSegment == 1 {
            let value = text(document.source,size:12,mono:true,inline:false)
            value.setAccessibilityIdentifier("markdown-raw"); append(value); return
        }
        for block in document.blocks.prefix(1000) {
            switch block {
            case let .heading(level,value):
                append(text(value,size:level == 1 ? 20 : level == 2 ? 17 : 14,bold:true))
                if level == 1 {
                    let rule = NSBox()
                    rule.boxType = .separator
                    rule.setAccessibilityIdentifier("markdown-heading-rule")
                    append(rule)
                }
            case let .paragraph(value): append(text(value))
            case let .quote(value): append(quote(value))
            case let .task(checked,value): append(task(value,checked:checked))
            case let .list(value): append(text(value))
            case .rule:
                let line = NSBox(); line.boxType = .separator; append(line)
            case let .table(rows):
                // Keep rendering bounded; Raw always contains the full source.
                let count = min(12,rows.map(\.count).max() ?? 0)
                guard count > 0 else { continue }
                let cells = rows.prefix(128).enumerated().map { index,row in
                    (0..<count).map { column -> NSView in
                        let field = text(column < row.count ? row[column] : "",size:12,bold:index == 0)
                        field.translatesAutoresizingMaskIntoConstraints = false
                        let cell = NSView()
                        cell.wantsLayer = true
                        cell.layer?.hbBg = index == 0 ? "subtle" : "content"
                        cell.addSubview(field)
                        let inset: CGFloat = count > 6 ? 3 : 9
                        NSLayoutConstraint.activate([
                            field.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:inset),
                            field.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-inset),
                            field.topAnchor.constraint(equalTo:cell.topAnchor,constant:8),
                            field.bottomAnchor.constraint(lessThanOrEqualTo:cell.bottomAnchor,constant:-8)
                        ])
                        return cell
                    }
                }
                let grid = NSGridView(views:cells)
                grid.xPlacement = .fill; grid.yPlacement = .fill
                grid.columnSpacing = 0; grid.rowSpacing = 1
                if let header = cells.first, let first = header.first {
                    for cell in header.dropFirst() { cell.widthAnchor.constraint(equalTo:first.widthAnchor).isActive = true }
                }
                grid.wantsLayer = true; grid.layer?.hbBg = "line"; grid.layer?.cornerRadius = 5
                grid.layer?.masksToBounds = true
                grid.setAccessibilityIdentifier("markdown-table"); append(grid)
                if rows.count > 128 || rows.contains(where:{ $0.count > 12 }) { append(text(L("内容较长，请切换 Raw 查看完整原文"),size:11,token:"text3")) }
            case let .code(language,source):
                let copy = HBtn(L("复制代码"),style:.gray)
                copy.sm = true
                copy.constrainToContent()
                copy.setAccessibilityIdentifier("markdown-copy-code")
                copy.onTap = {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(source,forType:.string)
                }
                let header = NSStackView(views:[text(language,size:11,token:"text3",inline:false),NSView(),copy]); header.spacing = 8
                let code = text(source,size:12,mono:true,inline:false)
                let highlighted = NSMutableAttributedString(attributedString:code.attributedStringValue)
                if let regex = try? NSRegularExpression(pattern:#"\b(?:func|let|var|if|else|return|class|struct|def|import|from|const|function|for|while|true|false|null|nil)\b|\b[0-9]+\b|\"[^\"\n]*\"|'[^'\n]*'"#) {
                    for hit in regex.matches(in:source,range:NSRange(source.startIndex...,in:source)) {
                        highlighted.addAttribute(.foregroundColor,value:Theme.dyn("blue"),range:hit.range)
                    }
                }
                code.attributedStringValue = highlighted; code.setAccessibilityIdentifier("markdown-code")
                let divider = NSBox()
                divider.boxType = .separator
                divider.setAccessibilityIdentifier("markdown-code-rule")
                let stack = NSStackView(views:[header,divider,code]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
                stack.edgeInsets = .init(top:10,left:12,bottom:12,right:12)
                stack.wantsLayer = true; stack.layer?.hbBg = "subtle"; stack.layer?.cornerRadius = 8
                stack.layer?.borderWidth = 1; stack.layer?.hbBorder = "line"
                divider.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-24).isActive = true
                header.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-24).isActive = true
                code.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-24).isActive = true
                append(stack)
            }
        }
        if document.blocks.count > 1000 { append(text(L("内容较长，请切换 Raw 查看完整原文"),size:11,token:"text3")) }
    }
}
