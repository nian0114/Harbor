import AppKit
import HarborKit

/// 终端查找条（对齐 linux hb-find-bar.c）：
///   entry + n/总数 + ↑↓ 循环 + ×；
///   Enter=下一个 ⇧Enter=上一个；Esc 关条不进 session。
/// 绑定当前焦点 pane 的 TerminalView（Workspace.findHost 承载）。
final class FindBar: NSView, NSTextFieldDelegate {
    private weak var term: TerminalView?
    var onClose: (() -> Void)?
    var onChange: ((Int, Int) -> Void)?   // dev hook 用

    static let height:CGFloat = 42 // 29pt buttons + 6pt above/below + 1pt bottom rule.
    let fieldWrap = FindFieldBox()
    let searchIco = NSImageView()
    let field = NSTextField()
    let count = NSTextField(labelWithString: "0/0")
    private let bottomRule = NSView()
    private(set) var iconBtns: [FindIconButton] = []
    private var themeObserver:NSObjectProtocol?
    private var findObserver:NSObjectProtocol?

    override init(frame f:NSRect) {
        super.init(frame:f)
        wantsLayer = true; bottomRule.wantsLayer = true
        setAccessibilityIdentifier("find-bar")
        field.placeholderString = L("在 scrollback 中搜索…")
        field.font = .systemFont(ofSize:12.5); field.focusRingType = .none
        field.isBezeled = false; field.drawsBackground = false; field.delegate = self
        field.setAccessibilityIdentifier("find-field")
        field.setAccessibilityLabel(L("在 scrollback 中搜索…"))
        fieldWrap.input = field; fieldWrap.addSubview(field)
        count.font = .monospacedSystemFont(ofSize:11.5,weight:.regular)
        count.alignment = .center; count.setAccessibilityIdentifier("find-count")
        iconBtns = [
            FindIconButton(icon:"up",label:L("上一个 (⇧Enter)"),target:self,action:#selector(onPrev),id:"find-prev"),
            FindIconButton(icon:"down",label:L("下一个 (Enter)"),target:self,action:#selector(onNext),id:"find-next"),
            FindIconButton(icon:"x",label:L("关闭 (Esc)"),target:self,action:#selector(onCloseBtn),id:"find-close"),
        ]
        [searchIco,fieldWrap,count,bottomRule].forEach { addSubview($0) }
        iconBtns.forEach { addSubview($0) }
        applyTermTheme(.for("harbor"))
    }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize:NSSize { NSSize(width:NSView.noIntrinsicMetric,height:Self.height) }
    override func layout() {
        super.layout()
        let center = CGFloat(1+6)+29/2
        searchIco.frame = NSRect(x:12,y:center-6.5,width:13,height:13)
        let labelSize = count.alignmentRect(forFrame:NSRect(origin:.zero,size:count.intrinsicContentSize)).size
        let countWidth = max(38,ceil(labelSize.width))
        let fieldWidth = max(0,min(340,bounds.width-24-13-5*7-countWidth-76))
        fieldWrap.frame = NSRect(x:32,y:center-13.5,width:fieldWidth,height:27)
        field.frame = field.frame(forAlignmentRect:NSRect(x:11,y:6,width:max(0,fieldWidth-22),height:15))
        count.frame = count.frame(forAlignmentRect:NSRect(x:fieldWrap.frame.maxX+7,y:center-7,width:countWidth,height:14))
        var x = fieldWrap.frame.maxX+7+countWidth+7
        for button in iconBtns {
            button.frame = NSRect(x:x,y:7,width:button.intrinsicContentSize.width,height:29)
            x += button.frame.width+7
        }
        bottomRule.frame = NSRect(x:0,y:0,width:bounds.width,height:1)
        fieldWrap.refreshFocus()
    }
    private func applyTermTheme(_ t:TermTheme) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = t.bar.color.cgColor
        bottomRule.layer?.backgroundColor = t.line.color.cgColor
        fieldWrap.applyTheme(t)
        searchIco.image = hbIcon("search",size:13,tint:t.title.color)
        field.textColor = t.fg.color
        field.placeholderAttributedString = NSAttributedString(string:L("在 scrollback 中搜索…"),attributes:[.foregroundColor:t.muted.color])
        count.textColor = t.dim.color
        iconBtns.forEach { $0.applyTheme(t) }
        CATransaction.commit()
    }

    // ---- 生命周期 ----
    func bind(_ t: TerminalView) {
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
        if let findObserver { NotificationCenter.default.removeObserver(findObserver) }
        term = t
        applyTermTheme(t.theme)
        themeObserver = NotificationCenter.default.addObserver(forName:TerminalView.nTheme,object:t,queue:.main) { [weak self,weak t] _ in
            guard let self,let t, self.term === t else { return }
            self.applyTermTheme(t.theme)
        }
        findObserver = NotificationCenter.default.addObserver(forName:TerminalView.nFind,object:t,queue:.main) { [weak self,weak t] _ in
            guard let self,let t,self.term === t else { return }
            self.refresh()
        }
    }
    deinit {
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
        if let findObserver { NotificationCenter.default.removeObserver(findObserver) }
    }

    func open() {
        field.stringValue = ""
        updateCount(0, 0)
        window?.makeFirstResponder(field)
    }
    @objc private func onCloseBtn() { onClose?() }
    @objc private func onPrev() { step(-1) }
    @objc private func onNext() { step(1) }
    private func step(_ dir: Int) {
        _ = term?.findStep(dir)
        refresh()
    }
    private func refresh() {
        guard let t = term else { return }
        let (c, n) = t.findCounts()
        updateCount(c, n)
    }
    private func updateCount(_ c: Int, _ n: Int) {
        count.stringValue = term?.findError == nil ? "\(c)/\(n)" : L("查询过长")
        count.toolTip = term?.findError
        count.setAccessibilityHelp(term?.findError)
        needsLayout = true
        onChange?(c, n)
    }
    /// dev hook：当前计数文本
    var countText: String { count.stringValue }
    /// dev hook：设 needle（走 controlTextDidChange 同路）
    func devSet(_ s: String) {
        field.stringValue = s
        controlTextDidChange(Notification(name: .init("dev")))
    }
    /// dev hook：上/下一条
    func devStep(_ dir: Int) { step(dir) }

    // ---- 输入 ----
    func controlTextDidBeginEditing(_ notification:Notification) { fieldWrap.refreshFocus() }
    func controlTextDidEndEditing(_ notification:Notification) {
        fieldWrap.refreshFocus()
        DispatchQueue.main.async { [weak self] in self?.fieldWrap.refreshFocus() }
    }
    func controlTextDidChange(_ n: Notification) {
        guard let t = term else { return }
        let total = t.findSet(field.stringValue)
        if total > 0 {
            let (c, _) = t.findCounts()
            updateCount(c, total)
        } else {
            updateCount(0, 0)
        }
    }
    /// Enter/⇧Enter/Esc —— NSTextField 走 control(_:textView:doCommandBy:)
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy sel: Selector) -> Bool {
        if [#selector(NSResponder.insertNewline(_:)),#selector(NSResponder.insertLineBreak(_:)),#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))].contains(sel) {
            if textView.hasMarkedText() { return false }
            let previous = sel == #selector(NSResponder.insertLineBreak(_:)) || NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            step(previous ? -1 : 1)
            return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        return false
    }
}
