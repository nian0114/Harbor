import AppKit
import CHarbor
import HarborKit

private final class ToolButton: FocusVisibleButton {
    var hit: (() -> Void)?
    var hover: NSColor = .clear
    var base: NSColor = .clear
    init(_ name:String, _ icon:String?, _ theme:TermTheme, selected:Bool = false, action:@escaping () -> Void) {
        super.init(frame:.zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 7
        title = ""
        toolTip = name
        setAccessibilityLabel(name)
        base = selected ? theme.ansi[2].color.withAlphaComponent(0.15) : .clear
        hover = selected ? base : theme.border.color
        layer?.backgroundColor = base.cgColor
        if let icon {
            image = hbIcon(icon,size:18,tint:selected ? theme.ansi[2].color : theme.title.color)
            imagePosition = .imageOnly
        }
        target = self
        self.action = #selector(pressed)
        hit = action
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseEnteredAndExited,.inVisibleRect],owner:self))
    }
    required init?(coder:NSCoder) { nil }
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        (superview as? ToolRow)?.update()
        return result
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        DispatchQueue.main.async { [weak self] in (self?.superview as? ToolRow)?.update() }
        return result
    }
    override func mouseEntered(with event:NSEvent) { layer?.backgroundColor = hover.cgColor }
    override func mouseExited(with event:NSEvent) { layer?.backgroundColor = base.cgColor }
    @objc private func pressed() { hit?() }
}

private final class ToolRow: NSView {
    let main: NSButton
    let actions: [NSButton]
    var over = false
    init(_ main:NSButton, actions:[NSButton]) {
        self.main = main
        self.actions = actions
        super.init(frame:.zero)
        addSubview(main)
        actions.forEach { addSubview($0) }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseEnteredAndExited,.inVisibleRect],owner:self))
        update()
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        main.frame = NSRect(x:0,y:0,width:max(0,bounds.width-CGFloat(actions.count)*30),height:bounds.height)
        for (i,b) in actions.enumerated() {
            b.frame = NSRect(x:main.frame.maxX+CGFloat(i)*30,y:bounds.midY-15,width:30,height:30)
        }
    }
    override func mouseEntered(with event:NSEvent) { over = true; update() }
    override func mouseExited(with event:NSEvent) { over = false; update() }
    func update() {
        let visible = over || (window?.firstResponder as? NSView)?.isDescendant(of:self) == true
        actions.forEach { $0.alphaValue = visible ? 1 : 0.01 }
    }
}

private final class ToolDocument: NSView {
    override var isFlipped:Bool { true }
}

final class AssistPanel: NSView, NSSearchFieldDelegate {
    var onClose: (() -> Void)?
    private var theme = TermTheme.for("harbor")
    private var page = "snip"
    private weak var leaf: TermTab?
    private weak var session: Session?
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let list = ToolDocument()
    private var buttons: [NSView] = []
    private var height:CGFloat = 0
    private var main: MainWindow? { window as? MainWindow }
    override var isFlipped:Bool { true }

    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        search.delegate = self
        search.setAccessibilityIdentifier("assist-search")
        search.sendsSearchStringImmediately = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        addSubview(search); addSubview(scroll)
        NotificationCenter.default.addObserver(self,selector:#selector(historyChanged),name:TerminalToolHistory.changed,object:nil)
        reload()
    }
    required init?(coder:NSCoder) { nil }
    func bind(_ target:TermTab?) {
        guard target !== leaf || target?.session !== session else { return }
        leaf = target
        session = target?.session
        search.stringValue = ""
        reload()
    }
    @objc private func historyChanged(_ note:Notification) {
        if page == "history", let history = note.object as? TerminalToolHistory, history === session?.toolHistory {
            reload()
        }
    }
    func applyTheme(_ t:TermTheme) { theme = t; reload() }
    func controlTextDidChange(_ obj:Notification) { rows() }
    override func layout() {
        super.layout()
        let w = bounds.width
        for (i,b) in buttons.enumerated() {
            b.frame = NSRect(x:i < 3 ? 12+CGFloat(i)*42 : w-46,y:i < 4 ? 12 : 60,width:34,height:34)
        }
        search.frame = NSRect(x:12,y:64,width:max(0,w-66),height:26)
        let top:CGFloat = page == "theme" ? 58 : 104
        scroll.frame = NSRect(x:10,y:top,width:max(0,w-20),height:max(0,bounds.height-top-8))
        list.setFrameSize(NSSize(width:scroll.contentSize.width,height:height))
        for row in list.subviews { row.setFrameSize(NSSize(width:list.bounds.width,height:row.frame.height)) }
    }
    private func reload() {
        layer?.backgroundColor = theme.line.color.cgColor
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        for (id,icon,title) in [("snip","braces",L("代码片段")),("history","clock",L("命令历史")),("theme","palette",L("终端外观"))] {
            let b = ToolButton(title,icon,theme,selected:page == id) { [weak self] in
                guard let self else { return }
                page = id; search.stringValue = ""; reload()
                list.scroll(.zero)
            }
            b.setAccessibilityIdentifier("assist-tab-"+id)
            buttons.append(b)
        }
        buttons.append(ToolButton(L("收起工具栏"),"x",theme) { [weak self] in self?.onClose?() })
        search.isHidden = page == "theme"
        search.placeholderString = page == "snip" ? L("搜索代码片段…") : L("搜索历史…")
        if page == "snip" {
            buttons.append(ToolButton(L("新建代码片段"),"plus",theme) { [weak self] in self?.edit() })
        } else if page == "history" {
            let allowed = session?.toolHistory.allowed == true
            let b = ToolButton(allowed ? L("撤销历史授权") : L("授权读取 Shell 历史"),allowed ? "shield" : "lock",theme,selected:allowed) { [weak self] in self?.authorize() }
            b.isEnabled = session?.alive == true && (leaf?.isSSHLeaf == true || session?.isLocal == true)
            b.setAccessibilityIdentifier("assist-history-access")
            buttons.append(b)
        }
        buttons.forEach { addSubview($0) }
        rows()
    }
    private func add(_ v:NSView, _ h:CGFloat) {
        v.frame = NSRect(x:0,y:height,width:list.bounds.width,height:h)
        list.addSubview(v)
        height += h+2
    }
    private func heading(_ text:String) {
        let label = NSTextField(labelWithString:text)
        label.font = .systemFont(ofSize:12,weight:.medium)
        label.textColor = theme.title.color
        label.lineBreakMode = .byTruncatingTail
        height += 8
        add(label,22)
    }
    private func rows() {
        list.subviews.forEach { $0.removeFromSuperview() }
        height = 0
        defer { needsLayout = true }
        let query = search.stringValue
        func matches(_ s:String) -> Bool { query.isEmpty || s.localizedCaseInsensitiveContains(query) }
        if page == "theme" { appearanceRows(); return }
        if page == "snip" {
            let items = Vault.shared.list("snippet")
            defer { items.forEach { hb_obj_free($0) } }
            let filtered = items.filter { matches(hb_obj_get_str($0,"title").str) || matches(hb_obj_get_str($0,"body").str) }
            heading(L("代码片段")+" · "+String(filtered.count))
            for item in filtered {
                let id = hb_obj_id(item).str
                let title = hb_obj_get_str(item,"title").str
                let body = hb_obj_get_str(item,"body").str
                let fill = commandButton(body,title:title) { [weak self] in self?.main?.sendSnippet(id:id,execute:false) }
                let edit = ToolButton(L("编辑代码片段"),"wand",theme) { [weak self] in self?.edit(id:id) }
                let run = ToolButton(L("发送并执行"),"play",theme) { [weak self] in self?.main?.sendSnippet(id:id,execute:true) }
                add(ToolRow(fill,actions:[edit,run]),52)
            }
            return
        }
        guard let history = session?.toolHistory else { heading(L("暂无命令历史")); return }
        for (name,values) in [(L("当前会话"),history.current),("~/.bash_history",history.bash),("~/.zsh_history",history.zsh)] {
            let commands = values.reversed().filter(matches)
            guard !commands.isEmpty else { continue }
            heading(name+" · "+String(commands.count))
            for command in commands {
                let fill = commandButton(command,title:nil) { [weak self] in self?.main?.fillHistory(command) }
                let copy = ToolButton(L("复制"),"copy",theme) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command,forType:.string)
                }
                let save = ToolButton(L("保存为代码片段"),"braces",theme) { [weak self] in self?.edit(body:command) }
                add(ToolRow(fill,actions:[copy,save]),38)
            }
        }
        if history.loading { heading(L("正在读取历史…")) }
        else if history.failed { heading(L("无法读取 Shell 历史")) }
        else if history.allowed && history.bash.isEmpty && history.zsh.isEmpty { heading(L("历史文件为空或不可用")) }
        else if height == 0 { heading(query.isEmpty ? L("暂无命令历史") : L("无匹配结果")) }
    }
    private func commandButton(_ body:String,title:String?,action:@escaping ()->Void) -> NSButton {
        let button = ToolButton(body,nil,theme,action:action)
        let text = NSMutableAttributedString()
        if let title {
            text.append(NSAttributedString(string:title+"\n",attributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium),.foregroundColor:theme.fg.color]))
        }
        text.append(NSAttributedString(string:body.components(separatedBy:.newlines).joined(separator:" "),attributes:[.font:NSFont.monospacedSystemFont(ofSize:12,weight:.regular),.foregroundColor:theme.title.color]))
        button.alignment = .left
        button.cell?.lineBreakMode = .byTruncatingTail
        button.attributedTitle = text
        return button
    }
    private func edit(id:String? = nil, body:String? = nil) {
        guard let window else { return }
        let object = id.flatMap { Vault.shared.get($0) }
        defer { if let object { hb_obj_free(object) } }
        let store = HostStore(); store.reload()
        SnippetsPage.presentEditor(in:window,existing:object,prefillBody:body,hostLabel:{ id in
            store.hosts.first { $0.id == id }?.label ?? id
        }) { [weak self] in self?.rows() }
    }
    private func authorize() {
        guard let window, let session, session.alive else { return }
        if session.toolHistory.allowed { session.toolHistory.revoke(); return }
        let alert = NSAlert()
        alert.messageText = L("允许读取 Shell 历史？")
        let target:String
        if session.isLocal { target = NSUserName()+" · "+L("本地") }
        else if let ssh = leaf as? SSHTab { target = ssh.conn.sshUser+"@"+ssh.hostDisplayName }
        else { return }
        alert.informativeText = target+"\n~/.bash_history\n~/.zsh_history\n\n"+L("历史命令可能包含敏感信息。仅本次会话可见，不同步，可随时撤销。")
        alert.addButton(withTitle:L("仅本次允许"))
        alert.addButton(withTitle:L("取消"))
        DialogRegistry.shared.present(alert:alert,kind:"shell-history",in:window,requiresExplicitAction:true) { [weak self,weak session] ok in
            guard ok, let session, self?.leaf?.session === session, self?.window != nil else { return }
            session.allowToolHistory()
        }
    }
    private func preference(_ key:String,_ value:String) {
        Vault.shared.setSetting(key,value)
        for case let w as MainWindow in NSApp.windows { w.applySettings() }
        applyTheme(.for(Vault.shared.setting("theme")))
    }
    @objc private func fontPicked(_ sender:NSPopUpButton) {
        if let value = sender.selectedItem?.representedObject as? String { preference("font_family",value) }
    }
    private func appearanceRows() {
        let font = NSPopUpButton()
        font.target = self; font.action = #selector(fontPicked(_:))
        let current = Vault.shared.setting("font_family") ?? TerminalPreferences.defaultFont
        var names = ["system","SF Mono","Menlo","Monaco","Fira Code","JetBrains Mono"]
        if !names.contains(current) { names.append(current) }
        for name in names {
            font.addItem(withTitle:name == "system" ? L("系统等宽") : name)
            font.lastItem?.representedObject = name
        }
        font.selectItem(at:names.firstIndex(of:current) ?? 0)
        let size = Int(leaf?.term?.fontSize ?? 13)
        let controls = NSStackView(views:[font])
        for delta in [-1,1] {
            if delta == 1 {
                let label = NSTextField(labelWithString:String(size))
                label.textColor = theme.fg.color; controls.addArrangedSubview(label)
            }
            let b = ToolButton(delta < 0 ? L("减小字号") : L("增大字号"),delta < 0 ? "minus" : "plus",theme) { [weak self] in
                self?.preference("font_size",String(size+delta))
            }
            b.isEnabled = (10...20).contains(size+delta)
            b.widthAnchor.constraint(equalToConstant:26).isActive = true
            controls.addArrangedSubview(b)
        }
        add(controls,34)
        heading(L("终端主题"))
        for t in TermTheme.all {
            let selected = theme.id == t.id
            let b = ToolButton(t.name,nil,theme,selected:selected) { [weak self] in self?.preference("theme",t.id) }
            b.image = NSImage(size:NSSize(width:76,height:42),flipped:false) { rect in
                t.bg.color.setFill()
                NSBezierPath(roundedRect:rect,xRadius:5,yRadius:5).fill()
                for (i,color) in [t.ansi[2],t.fg,t.dim].enumerated() {
                    color.color.setFill()
                    NSBezierPath(roundedRect:NSRect(x:8,y:29-i*9,width:60-i*13,height:4),xRadius:2,yRadius:2).fill()
                }
                return true
            }
            b.imagePosition = .imageLeading
            b.alignment = .left
            b.attributedTitle = NSAttributedString(string:"  "+t.name+(selected ? "  ✓" : ""),attributes:[.foregroundColor:selected ? theme.ansi[2].color : theme.fg.color,.font:NSFont.systemFont(ofSize:13)])
            b.setAccessibilityIdentifier("assist-theme-"+t.id)
            add(b,54)
        }
    }
}

/// Assistant callback adapter; shares the same tactile blue control and inputs.
final class GSwitch: VSwitch {
    var onChange: ((Bool) -> Void)?
    override init(frame f: NSRect) {
        super.init(frame:f)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant:38).isActive = true
        heightAnchor.constraint(equalToConstant:22).isActive = true
    }
    required init?(coder:NSCoder) { fatalError() }
    override func activate() {
        guard isEnabled else { return }
        setOn(!isOn)
        onChange?(isOn)
    }
}
