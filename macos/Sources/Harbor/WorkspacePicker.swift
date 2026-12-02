import AppKit
import HarborKit

/// An empty split is a choice, never an implicit second connection.
final class WorkspacePickerTab: TermTab {
    private let picker = WorkspaceHostPicker()
    override var wsIconName: String { "plus" }
    override var wsHeadTitle: String { L("新建分屏 · 选择主机") }
    init() {
        super.init(title:L("新建分屏 · 选择主机"),view:picker)
        picker.choose = { [weak self] id in
            guard let self, let workspace = self.wsLeaf,
                  let window = workspace.view.window as? MainWindow else { return }
            let leaf: TermTab
            if id == "local" { leaf = TermTab.local(rows:24,cols:80) }
            else {
                let store = HostStore(); store.reload()
                guard let host = store.hosts.first(where: { $0.id == id && HostRoutes.isSSH($0) }),
                      HostRoutes.validate([id],targetID:nil,hosts:store.hosts) == nil else {
                    picker.reload(); return
                }
                leaf = SSHTab(hostId:id,quickTarget:nil,window:window,title:host.label)
            }
            workspace.replacePicker(self,with:leaf)
        }
    }
    override func startSession() {}
    override func wsClone() -> TermTab? { nil }
    func applyTheme(_ theme:TermTheme) { picker.applyTheme(theme) }
}

private final class WorkspaceHostPicker: NSView {
    var choose: ((String) -> Void)?
    private let titleLabel = NSTextField(labelWithString:L("选择要连接到此分屏的主机"))
    private let scroll = NSScrollView()
    private let list = NSStackView()
    private var buttons: [NSButton] = []
    private var observer: NSObjectProtocol?
    private var theme = TermTheme.for("harbor")
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        setAccessibilityIdentifier("pane-host-picker")
        titleLabel.font = .systemFont(ofSize:14,weight:.semibold)
        addSubview(titleLabel); addSubview(scroll)
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        list.orientation = .vertical; list.alignment = .leading; list.spacing = 8
        scroll.documentView = list
        observer = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] _ in self?.reload() }
        reload()
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    func reload() {
        list.arrangedSubviews.forEach { list.removeArrangedSubview($0); $0.removeFromSuperview() }; buttons=[]
        let store = HostStore(); store.reload()
        let targets = [("local",L("Local · 本机终端"))] + store.hosts.filter { HostRoutes.isSSH($0) && HostRoutes.validate([$0.id],targetID:nil,hosts:store.hosts) == nil }.map { ($0.id,$0.label+"\nssh · "+($0.user.isEmpty ? L("连接时输入") : $0.user)) }
        for (id,label) in targets {
            let button = NSButton(title:label,target:self,action:#selector(pick(_:)))
            button.identifier = .init(id); button.setAccessibilityIdentifier("pane-pick-"+id)
            button.isBordered = false; button.alignment = .left; button.font = .systemFont(ofSize:12)
            button.cell?.wraps = true; button.wantsLayer = true; button.layer?.cornerRadius = 8
            button.translatesAutoresizingMaskIntoConstraints = false
            list.addArrangedSubview(button); buttons.append(button)
            button.heightAnchor.constraint(equalToConstant:54).isActive = true
            button.widthAnchor.constraint(equalTo:list.widthAnchor).isActive = true
        }
        applyTheme(theme); needsLayout = true
    }
    func applyTheme(_ value:TermTheme) {
        theme=value; layer?.backgroundColor=value.bg.color.cgColor; titleLabel.textColor=value.title.color
        for button in buttons { button.contentTintColor=value.title.color; button.layer?.backgroundColor=value.line.color.cgColor }
    }
    override func layout() {
        super.layout()
        let width=max(0,min(430,bounds.width-40)), height=min(max(0,bounds.height-90),CGFloat(buttons.count)*62)
        titleLabel.frame=NSRect(x:(bounds.width-width)/2,y:bounds.midY+height/2+14,width:width,height:20)
        scroll.frame=NSRect(x:(bounds.width-width)/2,y:bounds.midY-height/2-14,width:width,height:height)
        list.frame=NSRect(x:0,y:0,width:width,height:CGFloat(buttons.count)*62)
    }
    @objc private func pick(_ sender:NSButton) { if let id=sender.identifier?.rawValue { choose?(id) } }
}
