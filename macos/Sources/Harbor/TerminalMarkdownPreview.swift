import AppKit
import CHarbor
import HarborKit

final class TerminalMarkdownPreview {
    private weak var leaf: TermTab?
    private(set) var document: MarkdownDocument?
    private(set) var candidatePath: String?
    private var command = ""
    private var startPosition: Position?
    private var fallbackPosition: Position?
    private var idleCheck: DispatchWorkItem?
    private var revision = UUID()
    private var loading = false
    private var reader: MarkdownRemoteReader?
    private(set) var pill: NSView?
    private var shortcutObserver: NSObjectProtocol?
    private(set) var drawer: MarkdownDrawer?
    private var monitor: Any?
    private weak var host: MainWindow?
    init(leaf:TermTab) { self.leaf = leaf }
    deinit { hidePill(); idleCheck?.cancel(); if let monitor { NSEvent.removeMonitor(monitor) }; reader?.cancel() }
    struct Position {
        let pushed: Int64,row: Int32,col: Int32
        init?(_ value:String) {
            let values = value.split(separator:":")
            guard values.count == 3,let pushed = Int64(values[0]),pushed >= 0,
                  let row = Int32(values[1]),row >= 0,let col = Int32(values[2]),col >= 0 else { return nil }
            self.pushed = pushed; self.row = row; self.col = col
        }
        var absoluteRow:Int64 { pushed.addingReportingOverflow(Int64(row)).overflow ? Int64.max : pushed+Int64(row) }
    }
    func submitted(_ command:String) {
        begin(command)
        guard let vt = leaf?.session?.vt else { return }
        hb_vt_lock(vt); defer { hb_vt_unlock(vt) }
        var row:Int32 = 0,col:Int32 = 0
        hb_vt_cursor(vt,&row,&col,nil,nil,nil)
        fallbackPosition = Position("\(hb_vt_total_pushed(vt)):\(row+1):0")
    }
    private func begin(_ command:String) {
        self.command = command; candidatePath = MarkdownDocument.commandPath(command)
        document = nil; hidePill(); cancelRead(); idleCheck?.cancel()
    }
    func receive(_ event:hb_sess_event) {
        switch event.type {
        case HB_SESS_EV_COMMAND:
            if command != event.text.str { begin(event.text.str) }
        case HB_SESS_EV_OSC133:
            if event.mark == 67 { startPosition = Position(event.text.str) }
            if event.mark == 68 {
                idleCheck?.cancel()
                if event.code == 0 { inspect(end:Position(event.text.str)) }
                startPosition = nil; fallbackPosition = nil; command = ""
            }
        case HB_SESS_EV_OUTPUT:
            guard !command.isEmpty,startPosition == nil else { return }
            idleCheck?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.inspectWhenIdle() }
            idleCheck = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:work)
        case HB_SESS_EV_EXIT: idleCheck?.cancel()
        default: break
        }
    }
    private func inspectWhenIdle() {
        guard let session = leaf?.session,session.alive,let native = session.sess,
              let prefix = hb_session_input_prefix(native) else { return }
        defer { free(prefix) }
        guard String(cString:prefix).isEmpty else { return }
        inspect(end:nil); command = ""; fallbackPosition = nil
    }
    private func inspect(end:Position?) {
        guard let session = leaf?.session,let vt = session.vt else { return }
        hb_vt_lock(vt)
        var rows:Int32 = 0,cols:Int32 = 0; hb_vt_size(vt,&rows,&cols)
        let pushed = Int64(clamping:hb_vt_total_pushed(vt)),history = hb_vt_scrollback_count(vt)
        let origin = startPosition ?? fallbackPosition
        var cursorRow:Int32 = 0
        hb_vt_cursor(vt,&cursorRow,nil,nil,nil,nil)
        var stop = min(rows-1,Int32(clamping:end.map { $0.absoluteRow-pushed } ?? Int64(cursorRow)))
        var lastColumn = min(cols,1024)
        if let end {
            if end.col == 0 { stop -= 1 }
            else { lastColumn = min(lastColumn,end.col) }
        }
        else { stop -= 1 }
        let unclipped = Int32(clamping:origin.map { $0.absoluteRow-pushed } ?? Int64(stop)-120)
        let begin = max(-min(history,256),unclipped)
        let firstColumn = begin == unclipped ? min(origin?.col ?? 0,max(0,cols-1)) : 0
        let alternative = hb_vt_altscreen(vt)
        let raw = !alternative && begin <= stop && cols > 0 ? hb_vt_get_text(vt,begin,firstColumn,stop,lastColumn,false) : nil
        let text = raw.map { String(cString:$0) } ?? ""
        if let raw { free(raw) }; hb_vt_unlock(vt)
        guard text.utf8.count <= MarkdownDocument.maximumBytes else { return }
        if candidatePath != nil || ((startPosition != nil || fallbackPosition != nil) && MarkdownDocument.looksLikeMarkdown(text)) {
            offer(text,path:candidatePath)
        }
    }
    func offer(_ source:String,path:String? = nil) {
        guard let document = MarkdownDocument(source) else { return }
        self.document = document; candidatePath = path
        showPill()
    }
    private func showPill() {
        hidePill(); guard let leaf,let term = leaf.term,!term.isHiddenOrHasHiddenAncestor else { return }
        let open = HBtn(L("预览 Markdown"),style:.ghost,sm:true,icon:"file")
        open.contentFontOverride = .systemFont(ofSize:11.5,weight:.semibold)
        open.iconSizeOverride = 13
        let openHeight = max(14,ceil(open.measuredTextSize.height)) + 6
        open.layer?.cornerRadius = openHeight/2
        func updateHint(_ button:HBtn) {
            let shortcut = ShortcutKit.shared.rows.first { $0.id == "markdown-preview" && !$0.key.isEmpty }
            button.toolTip = shortcut.map { $0.label + " · " + ShortcutTable.label(key:$0.key,mods:$0.mods) }
        }
        updateHint(open)
        shortcutObserver = NotificationCenter.default.addObserver(forName:ShortcutKit.bindingsChanged,
            object:nil,queue:.main) { [weak open] _ in
            if let open { updateHint(open) }
        }
        open.setAccessibilityIdentifier("markdown-preview-pill"); open.onTap = { [weak self] in self?.open() }
        let dismiss = HBtn("",style:.ghost,sm:true,icon:"x")
        dismiss.iconSizeOverride = 13
        dismiss.layer?.cornerRadius = 10
        dismiss.setAccessibilityLabel(L("关闭 Markdown 预览提示"))
        dismiss.setAccessibilityIdentifier("markdown-pill-dismiss"); dismiss.onTap = { [weak self] in self?.hidePill() }
        let row = NSStackView(views:[open,dismiss]); row.spacing = 2; row.edgeInsets = .init(top:4,left:7,bottom:4,right:5)
        row.alignment = .centerY
        NSLayoutConstraint.activate([
            open.widthAnchor.constraint(equalToConstant:ceil(open.measuredTextSize.width)+13+6+12),
            open.heightAnchor.constraint(equalToConstant:openHeight),
            dismiss.widthAnchor.constraint(equalToConstant:20),
            dismiss.heightAnchor.constraint(equalToConstant:20)
        ])
        row.wantsLayer = true; row.layer?.hbBgResolver = { Theme.c("subtle").color.withAlphaComponent(0.94).cgColor }; row.layer?.cornerRadius = (openHeight+8)/2
        row.layer?.borderWidth = 1; row.layer?.hbBorder = "line"
        row.translatesAutoresizingMaskIntoConstraints = false; leaf.view.addSubview(row)
        NSLayoutConstraint.activate([row.trailingAnchor.constraint(equalTo:leaf.view.trailingAnchor,constant:-12),row.bottomAnchor.constraint(equalTo:leaf.view.bottomAnchor,constant:(leaf as? SSHTab)?.fileDrop.progressPill == nil ? -12 : -90),row.widthAnchor.constraint(lessThanOrEqualTo:leaf.view.widthAnchor,constant:-20)])
        pill = row
    }
    func hidePill() {
        if let shortcutObserver { NotificationCenter.default.removeObserver(shortcutObserver) }
        shortcutObserver = nil
        pill?.removeFromSuperview()
        pill = nil
    }
    func open() {
        if let path = candidatePath,!path.contains("*") && !path.contains("?") { openPath(path); return }
        guard let document else { return }; show(document,title:L("Markdown 预览"))
    }
    func openPath(_ path:String) {
        guard !loading,MarkdownDocument.isMarkdownPath(path),let leaf else { return }
        let resolved:String
        if path.hasPrefix("/") { resolved = path }
        else if let cwd = leaf.session?.shellDirectory,cwd.hasPrefix("/") { resolved = (cwd as NSString).appendingPathComponent(path) }
        else {
            terminalInputFeedback(L("无法确定当前目录，请使用 Markdown 文件的绝对路径"),in:leaf.view); return
        }
        loading = true; revision = UUID(); let token = revision
        let completion:(Result<String,Error>) -> Void = { [weak self] result in
            guard let self,self.revision == token else { return }; self.loading = false; self.reader = nil
            switch result {
            case let .success(text):
                guard let document = MarkdownDocument(text) else { return }
                self.document = document; self.candidatePath = path; self.show(document,title:path)
            case .failure:
                if let leaf = self.leaf { terminalInputFeedback(L("无法读取 Markdown：仅支持 UTF-8 且不超过 256 KiB 的普通文件"),in:leaf.view) }
            }
        }
        if let ssh = leaf as? SSHTab {
            let reader = MarkdownRemoteReader(ssh:ssh,path:resolved,completion:completion); self.reader = reader; reader.start()
        } else if leaf.session?.isLocal == true { MarkdownFileReader.local(resolved,completion:completion) }
        else { completion(.failure(MarkdownReadError.target)) }
    }
    private func show(_ document:MarkdownDocument,title:String) {
        guard let leaf,let window = leaf.view.window as? MainWindow,!leaf.view.isHiddenOrHasHiddenAncestor else { return }
        close(restoreFocus:false); host = window
        let drawer = MarkdownDrawer(document:document,title:title,pinned:window.markdownPinned); self.drawer = drawer
        drawer.onPinChanged = { [weak window] pinned in window?.markdownPinned = pinned }
        drawer.onClose = { [weak self] in self?.close() }
        drawer.translatesAutoresizingMaskIntoConstraints = false; window.content.addSubview(drawer)
        NSLayoutConstraint.activate([drawer.trailingAnchor.constraint(equalTo:window.content.trailingAnchor),drawer.topAnchor.constraint(equalTo:window.content.topAnchor),drawer.bottomAnchor.constraint(equalTo:window.content.bottomAnchor),drawer.widthAnchor.constraint(equalTo:window.content.widthAnchor,multiplier:0.54).withPriority(750),drawer.widthAnchor.constraint(lessThanOrEqualToConstant:500)])
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]) { [weak self,weak window] event in
            guard let self,let window,event.window === window,window.attachedSheet == nil,let drawer = self.drawer else { return event }
            if event.type == .keyDown,event.keyCode == 53 { self.close(); return nil }
            if event.type != .keyDown,!drawer.pinned {
                let point = window.content.convert(event.locationInWindow,from:nil)
                if window.content.bounds.contains(point),!drawer.frame.contains(point) { self.close(restoreFocus:false) }
            }
            return event
        }
        ViewEntrance.show(drawer,duration:0.22,offset:12)
    }
    private func cancelRead() {
        guard loading else { return }
        revision = UUID()
        loading = false
        reader?.cancel()
        reader = nil
    }
    func close(restoreFocus:Bool = true) {
        cancelRead()
        drawer?.onPinChanged = nil
        drawer?.onClose = nil
        drawer?.removeFromSuperview(); drawer = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if restoreFocus,let leaf,!leaf.view.isHiddenOrHasHiddenAncestor { leaf.view.window?.makeFirstResponder(leaf.term) }
        host = nil
    }
    func invalidate() {
        idleCheck?.cancel(); hidePill(); close(restoreFocus:false)
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ value:Float) -> NSLayoutConstraint { priority = .init(rawValue:value); return self }
}
