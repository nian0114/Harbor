import AppKit
import HarborKit

// Keep editing active when clicking a candidate.
private final class BoardMentionTable:NSTableView {
    override var acceptsFirstResponder:Bool { false }
}

/// A local Board journal. This view has no terminal or delivery interface.
final class CollaborationBoardDrawer: NSView, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let board:CollaborationBoard
    private let title=NSTextField(labelWithString:"")
    private let pin=HBtn("",style:.ghost,sm:true,icon:"pin")
    private let feed=NSTextView(), composer=NSTextView()
    private let suggestions=BoardMentionTable(), popup=NSScrollView()
    private var popupHeight:NSLayoutConstraint!
    private var replacement:NSRange?
    private var choices=[String]()
    private var lastSnapshot:CollaborationBoardSnapshot?
    private(set) var pinned=false
    var onLayoutChange:(()->Void)?
    var onClose:(()->Void)?

    init(board:CollaborationBoard) {
        self.board=board
        super.init(frame:.zero)
        setAccessibilityIdentifier("collaboration-board")
        wantsLayer=true; layer?.hbBg="card"; layer?.masksToBounds=false
        layer?.shadowColor=Theme.RGBA(0x08121c).color.cgColor
        layer?.shadowOffset=CGSize(width:-16,height:0); layer?.shadowRadius=21
        let close=HBtn("",style:.ghost,sm:true,icon:"x")
        let mention=HBtn(L("@ 提及"),sm:true), send=HBtn("",style:.primary,sm:true,icon:"arrowRight")
        for (button,id,label) in [(pin,"pin",L("停靠协作板")),(close,"close",L("收起协作板")),
                                  (send,"post",L("发布到协作板")),(mention,"mention",L("@ 提及"))] {
            button.setAccessibilityIdentifier("board-"+id); button.setAccessibilityLabel(label); button.toolTip=label
        }
        pin.onTap={ [weak self] in
            guard let self else { return }
            self.pinned.toggle(); self.updateMode(); self.onLayoutChange?()
        }
        close.onTap={ [weak self] in self?.onClose?() }
        mention.onTap={ [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.composer)
            self.composer.insertText("@",replacementRange:self.composer.selectedRange())
        }
        send.onTap={ [weak self] in self?.post() }
        for control in [send,pin,close] {
            control.widthAnchor.constraint(equalToConstant:28).isActive=true
            control.heightAnchor.constraint(equalToConstant:28).isActive=true
        }
        send.layer?.cornerRadius=14
        title.font = .systemFont(ofSize:13,weight:.bold); title.hbText="text"
        title.lineBreakMode = .byTruncatingTail; title.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let header=NSStackView(views:[title,NSView(),pin,close]); header.spacing=8
        header.edgeInsets = .init(top:11,left:16,bottom:10,right:12)
        let feedScroll=scrolling(feed), inputScroll=scrolling(composer)
        feed.isEditable=false; feed.isSelectable=true; feed.setAccessibilityIdentifier("board-feed")
        feed.textContainerInset=NSSize(width:9,height:12)
        composer.delegate=self; composer.font = .systemFont(ofSize:12.5); composer.allowsUndo=true
        composer.setAccessibilityIdentifier("board-composer"); composer.setAccessibilityLabel(L("撰写协作板消息"))
        composer.textContainerInset=NSSize(width:6,height:7); composer.insertionPointColor=Theme.dyn("text")
        inputScroll.wantsLayer=true; inputScroll.layer?.cornerRadius=10; inputScroll.layer?.hbBg="card"
        inputScroll.layer?.borderWidth=1; inputScroll.layer?.hbBorder="line"
        inputScroll.heightAnchor.constraint(equalToConstant:60).isActive=true
        let hint=NSTextField(labelWithString:L("仅记录，不发送到终端"))
        hint.font = .systemFont(ofSize:10.5); hint.hbText="text3"; hint.toolTip=hint.stringValue
        hint.lineBreakMode = .byTruncatingTail; hint.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let controls=NSStackView(views:[mention,hint,NSView(),send]); controls.spacing=6
        let footer=NSStackView(views:[inputScroll,controls]); footer.orientation = .vertical; footer.spacing=6
        footer.edgeInsets = .init(top:10,left:11,bottom:11,right:11)
        for child in [inputScroll,controls] { child.widthAnchor.constraint(equalTo:footer.widthAnchor,constant:-22).isActive=true }
        for child in [header,footer] { child.wantsLayer=true; child.layer?.hbBg="sidebar" }
        for child in [header,feedScroll,footer] {
            child.translatesAutoresizingMaskIntoConstraints=false; addSubview(child)
            child.leadingAnchor.constraint(equalTo:leadingAnchor).isActive=true
            child.trailingAnchor.constraint(equalTo:trailingAnchor).isActive=true
        }
        suggestions.addTableColumn(NSTableColumn(identifier:.init("member")))
        suggestions.headerView=nil; suggestions.rowHeight=30; suggestions.intercellSpacing = .zero
        suggestions.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        suggestions.dataSource=self; suggestions.delegate=self; suggestions.backgroundColor=Theme.dyn("card")
        suggestions.target=self; suggestions.action=#selector(pickClicked)
        suggestions.setAccessibilityIdentifier("board-mentions")
        popup.documentView=suggestions; popup.hasVerticalScroller=true; popup.scrollerStyle = .overlay
        popup.wantsLayer=true; popup.layer?.cornerRadius=11; popup.layer?.borderWidth=1; popup.layer?.hbBorder="line"
        popup.translatesAutoresizingMaskIntoConstraints=false; popup.isHidden=true; addSubview(popup)
        popupHeight=popup.heightAnchor.constraint(equalToConstant:0)
        NSLayoutConstraint.activate([header.topAnchor.constraint(equalTo:topAnchor),
            feedScroll.topAnchor.constraint(equalTo:header.bottomAnchor),feedScroll.bottomAnchor.constraint(equalTo:footer.topAnchor),
            footer.bottomAnchor.constraint(equalTo:bottomAnchor),popupHeight,
            popup.leadingAnchor.constraint(equalTo:inputScroll.leadingAnchor),popup.trailingAnchor.constraint(equalTo:inputScroll.trailingAnchor),
            popup.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:2)])
        let separator=NSView()
        separator.translatesAutoresizingMaskIntoConstraints=false; separator.wantsLayer=true; separator.layer?.hbBg="line"
        addSubview(separator)
        NSLayoutConstraint.activate([separator.leadingAnchor.constraint(equalTo:leadingAnchor),
            separator.topAnchor.constraint(equalTo:topAnchor),separator.bottomAnchor.constraint(equalTo:bottomAnchor),
            separator.widthAnchor.constraint(equalToConstant:1)])
        updateMode()
    }
    required init?(coder:NSCoder) { nil }
    private func scrolling(_ text:NSTextView) -> NSScrollView {
        let scroll=NSScrollView(); scroll.hasVerticalScroller=true; scroll.scrollerStyle = .overlay
        scroll.verticalScroller=CollaborationScroller(); scroll.drawsBackground=false
        text.isRichText=false; text.drawsBackground=false; text.textColor=Theme.dyn("text")
        text.isHorizontallyResizable=false; text.isVerticallyResizable=true; text.autoresizingMask=[.width]
        text.textContainer?.widthTracksTextView=true
        scroll.documentView=text
        return scroll
    }
    private func updateMode() {
        pin.style=pinned ? .primary : .ghost
        pin.toolTip=pinned ? L("改为浮动协作板") : L("停靠协作板")
        pin.setAccessibilityLabel(pin.toolTip); pin.setAccessibilityValue(pinned)
        layer?.shadowOpacity=pinned ? 0 : 0.26
    }
    func focusComposer() { window?.makeFirstResponder(composer) }
    override func viewDidHide() { super.viewDidHide(); dismissMentions() }

    func refresh() {
        let state=board.snapshot
        if let old=lastSnapshot,old.messages == state.messages,old.ownerNotes == state.ownerNotes,
           old.ownerActions == state.ownerActions,old.engine.graph == state.engine.graph { return }
        let graph=state.engine.graph
        let names=Dictionary(uniqueKeysWithValues:graph.members.map { ($0.id,$0.name) })
        title.stringValue=String(format:L("共享协作板 · %d 人"),names.count)
        var entries=state.messages.map { message in
            let sender=names[message.sender] ?? String(message.sender.uuidString.prefix(8))
            let work=graph.work(message.workID)?.name ?? L("工作")
            return (message.createdAt,sender+" · "+work,message.summary,false)
        }
        entries += (state.ownerActions ?? []).map { ($0.createdAt,$0.kind.localizedTitle+" · "+$0.workName,$0.reason,false) }
        entries += (state.ownerNotes ?? []).map { ($0.createdAt,L("我的留言"),$0.text,true) }
        let result=NSMutableAttributedString()
        func append(_ text:String,_ token:String,_ font:NSFont) {
            result.append(NSAttributedString(string:text,attributes:[.foregroundColor:Theme.dyn(token),.font:font]))
        }
        if entries.isEmpty { append(L("暂无动态，输入 @ 可提及成员。"),"text3",.systemFont(ofSize:12)) }
        for (date,heading,body,manual) in entries.sorted(by:{ $0.0<$1.0 }) {
            append(heading,manual ? "blue" : "text",.systemFont(ofSize:11.5,weight:.bold))
            append("  "+date.formatted(date:.omitted,time:.shortened)+"\n","text3",.systemFont(ofSize:10.5))
            append(body+"\n\n","text",.systemFont(ofSize:12))
        }
        let follow=lastSnapshot == nil || feed.visibleRect.maxY>=feed.bounds.maxY-4
        lastSnapshot=state
        feed.textStorage?.setAttributedString(result)
        if follow { feed.scrollToEndOfDocument(nil) }
        if !popup.isHidden { updateMentions() }
    }
    private func post() {
        guard !composer.hasMarkedText(),!composer.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        do {
            try board.addOwnerNote(composer.string)
            composer.string=""; dismissMentions(); refresh(); feed.scrollToEndOfDocument(nil)
        } catch { terminalInputFeedback(L("留言未保存，请检查长度和本地存储空间"),in:self) }
    }
    func textDidChange(_ notification:Notification) { updateMentions() }
    func textViewDidChangeSelection(_ notification:Notification) { updateMentions() }
    func textDidEndEditing(_ notification:Notification) { dismissMentions() }
    private func dismissMentions() { popup.isHidden=true; replacement=nil; choices=[] }
    private func updateMentions() {
        let caret=composer.selectedRange(), text=composer.string as NSString
        guard !composer.hasMarkedText(),caret.length==0,caret.location<=text.length else { dismissMentions(); return }
        let prefix=text.substring(to:caret.location)
        guard let at=prefix.lastIndex(of:"@") else { dismissMentions(); return }
        let query=String(prefix[prefix.index(after:at)...])
        guard !query.contains(where:{ $0.isWhitespace }) else { dismissMentions(); return }
        let options=["all"]+board.snapshot.engine.graph.members.map { $0.name }
        choices=options.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        guard !choices.isEmpty else { dismissMentions(); return }
        let length=query.utf16.count+1
        replacement=NSRange(location:caret.location-length,length:length)
        popupHeight.constant=min(210,CGFloat(choices.count)*30)
        popup.isHidden=false; suggestions.reloadData(); select(0)
    }
    func numberOfRows(in tableView:NSTableView) -> Int { choices.count }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        guard choices.indices.contains(row) else { return nil }
        let label=NSTextField(labelWithString:"@"+choices[row]); label.toolTip=label.stringValue
        label.lineBreakMode = .byTruncatingTail; label.font = .systemFont(ofSize:12,weight:.semibold)
        return label
    }
    private func select(_ index:Int) {
        suggestions.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
        suggestions.scrollRowToVisible(index)
    }
    @objc private func pickClicked() { pick(suggestions.clickedRow) }
    private func pick(_ index:Int) {
        guard choices.indices.contains(index),let range=replacement else { return }
        let value="@"+choices[index]+" "
        dismissMentions(); focusComposer(); composer.insertText(value,replacementRange:range)
    }
    func textView(_ textView:NSTextView,doCommandBy command:Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if !popup.isHidden && !choices.isEmpty {
            switch command {
            case #selector(NSResponder.moveUp(_:)): select((suggestions.selectedRow+choices.count-1)%choices.count)
            case #selector(NSResponder.moveDown(_:)): select((suggestions.selectedRow+1)%choices.count)
            case #selector(NSResponder.cancelOperation(_:)): dismissMentions()
            case #selector(NSResponder.insertNewline(_:)): pick(suggestions.selectedRow)
            default: return false
            }
            return true
        }
        guard command == #selector(NSResponder.insertNewline(_:)),NSApp.currentEvent?.modifierFlags.contains(.shift) != true else { return false }
        post(); return true
    }
}
