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
    private var pillObservers: [NSObjectProtocol] = []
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
        let open = MarkdownPillButton(term:term,dismiss:false)
        let openHeight = open.intrinsicContentSize.height
        func updateHint(_ button:MarkdownPillButton) {
            let shortcut = ShortcutKit.shared.rows.first { $0.id == "markdown-preview" && !$0.key.isEmpty }
            button.toolTip = shortcut.map { $0.label + " · " + ShortcutTable.label(key:$0.key,mods:$0.mods) }
        }
        updateHint(open)
        let center = NotificationCenter.default
        pillObservers.append(center.addObserver(forName:ShortcutKit.bindingsChanged,
            object:nil,queue:.main) { [weak open] _ in
            if let open { updateHint(open) }
        })
        open.setAccessibilityIdentifier("markdown-preview-pill"); open.onTap = { [weak self] in self?.open() }
        let dismiss = MarkdownPillButton(term:term,dismiss:true)
        dismiss.setAccessibilityLabel(L("关闭 Markdown 预览提示"))
        dismiss.setAccessibilityIdentifier("markdown-pill-dismiss"); dismiss.onTap = { [weak self] in self?.hidePill() }
        let row = NSStackView(views:[open,dismiss]); row.spacing = 2; row.edgeInsets = .init(top:4,left:7,bottom:4,right:5)
        row.alignment = .centerY
        let surface = NSView()
        surface.wantsLayer = true
        let radius = (openHeight+8)/2
        surface.layer?.cornerRadius = radius
        let cast = NSShadow()
        cast.shadowColor = NSColor.black.withAlphaComponent(0.28)
        cast.shadowOffset = NSSize(width:0,height:-8)
        cast.shadowBlurRadius = 12 // CSS blur 24
        surface.shadow = cast
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .withinWindow
        blur.state = .active
        for view in [blur,row] {
            view.wantsLayer = true
            view.layer?.cornerRadius = radius
            view.layer?.masksToBounds = true
            view.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo:surface.leadingAnchor),
                view.trailingAnchor.constraint(equalTo:surface.trailingAnchor),
                view.topAnchor.constraint(equalTo:surface.topAnchor),
                view.bottomAnchor.constraint(equalTo:surface.bottomAnchor)])
        }
        row.layer?.borderWidth = 1
        func border(_ term: TerminalView) -> CGColor {
            ControlColorMotion.interpolate(term.theme.border.color,Theme.blue.color,fraction:0.42,space:.sRGB).cgColor
        }
        row.layer?.hbBorderResolver = { [weak term] in term.map(border) }
        row.layer?.backgroundColor = term.theme.bar.withAlpha(0.9).color.cgColor
        pillObservers.append(center.addObserver(forName:TerminalView.nTheme,object:term,queue:.main) {
            [weak term,weak row,weak open,weak dismiss] _ in
            guard let term else { return }
            row?.layer?.backgroundColor = term.theme.bar.withAlpha(0.9).color.cgColor
            row?.layer?.borderColor = border(term)
            open?.needsDisplay = true; dismiss?.needsDisplay = true
        })
        surface.translatesAutoresizingMaskIntoConstraints = false
        leaf.view.addSubview(surface)
        let trailing = surface.trailingAnchor.constraint(equalTo:leaf.view.trailingAnchor)
        let bottom = surface.bottomAnchor.constraint(equalTo:leaf.view.bottomAnchor).withPriority(999)
        NSLayoutConstraint.activate([
            open.heightAnchor.constraint(equalToConstant:openHeight),
            dismiss.widthAnchor.constraint(equalToConstant:20),dismiss.heightAnchor.constraint(equalToConstant:20),
            surface.widthAnchor.constraint(lessThanOrEqualTo:leaf.view.widthAnchor,constant:-20).withPriority(999),
            trailing,bottom])
        // The leaf already ends above the status bar. Transfers can start or
        // finish after an offer, and splitting a tab can reparent this leaf.
        weak var avoided: NSView?
        var clearance: NSLayoutConstraint?
        let position = { [weak leaf,weak surface] in
            guard let leaf,let surface else { return }
            let pane = leaf.wsLeaf?.isWorkspace == true
            let right: CGFloat = pane ? -10 : -16
            let inset: CGFloat = pane ? -10 : Workspace.statusBarHeight-38
            if trailing.constant != right { trailing.constant = right }
            if bottom.constant != inset { bottom.constant = inset }
            let progress = (leaf as? SSHTab)?.fileDrop.progressPill
            guard progress !== avoided else { return }
            clearance?.isActive = false
            avoided = progress
            clearance = progress.map { surface.bottomAnchor.constraint(lessThanOrEqualTo:$0.topAnchor,constant:-10) }
            clearance?.isActive = true
        }
        position()
        pillObservers.append(center.addObserver(forName:NSWindow.didUpdateNotification,object:leaf.view.window,
                                               queue:.main) { _ in position() })
        pill = surface
        leaf.view.layoutSubtreeIfNeeded()
        ViewEntrance.show(surface,duration:0.20,offset:6,scale:0.96,key:"markdown-pill-in")
    }
    func hidePill() {
        pillObservers.forEach(NotificationCenter.default.removeObserver)
        pillObservers.removeAll()
        pill?.removeFromSuperview()
        pill = nil
    }
    func open() {
        if let path = candidatePath,!path.contains("*") && !path.contains("?") { openPath(path); return }
        guard let document else { return }; show(document,title:L("Markdown 预览"))
    }
    private func remotePrompt() -> String {
        guard let vt = leaf?.session?.vt else { return "" }
        hb_vt_lock(vt); defer { hb_vt_unlock(vt) }
        var row:Int32 = 0,col:Int32 = 0
        hb_vt_cursor(vt,&row,&col,nil,nil,nil)
        guard col > 0,let line = hb_vt_get_text(vt,row,0,row,col,false) else { return "" }
        defer { free(line) }
        return String(cString:line)
    }
    func openPath(_ path:String) {
        guard !loading,MarkdownDocument.isMarkdownPath(path),let leaf else { return }
        let resolved:String
        if leaf is SSHTab {
            let cwd = leaf.session?.shellDirectory
            let prompt = cwd == nil && !path.hasPrefix("/") ? remotePrompt() : ""
            if let file = MarkdownDocument.remotePath(path,directory:cwd,prompt:prompt) {
                resolved = file
            } else if candidatePath == path,let document,MarkdownDocument.looksLikeMarkdown(document.source) {
                show(document,title:L("终端输出") + " · " + path)
                return
            } else {
                terminalInputFeedback(L("无法确定当前目录，请使用 Markdown 文件的绝对路径"),in:leaf.view)
                return
            }
        }
        else if path.hasPrefix("/") { resolved = path }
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
        // The preferred proportion must yield to the window's own size at the 500pt cap.
        NSLayoutConstraint.activate([
            drawer.trailingAnchor.constraint(equalTo:window.content.trailingAnchor),
            drawer.topAnchor.constraint(equalTo:window.content.topAnchor),
            drawer.bottomAnchor.constraint(equalTo:window.content.bottomAnchor),
            drawer.widthAnchor.constraint(equalTo:window.content.widthAnchor,multiplier:0.54).withPriority(490),
            drawer.widthAnchor.constraint(lessThanOrEqualToConstant:500)
        ])
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]) { [weak self,weak window] event in
            guard let self,let window,event.window === window,window.attachedSheet == nil,let drawer = self.drawer else { return event }
            if event.type == .keyDown,event.keyCode == 53 { self.close(); return nil }
            if event.type != .keyDown,!drawer.pinned {
                let point = window.content.convert(event.locationInWindow,from:nil)
                if window.content.bounds.contains(point),!drawer.frame.contains(point) { self.close(restoreFocus:false) }
            }
            return event
        }
        guard !ViewEntrance.reduceMotion,window.isVisible,let layer = drawer.layer else { return }
        let slide = CABasicAnimation(keyPath:"transform.translation.x")
        slide.fromValue = 30; slide.toValue = 0
        let fade = CABasicAnimation(keyPath:"opacity")
        fade.fromValue = 0; fade.toValue = 1
        let entrance = CAAnimationGroup()
        entrance.animations = [slide,fade]
        entrance.duration = 0.22
        entrance.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        ViewEntrance.add(entrance,to:layer,key:"markdown-drawer-in",owner:drawer)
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

private final class MarkdownPillButton: FocusVisibleButton {
    private weak var term: TerminalView?
    private let dismiss: Bool
    private var hovered = false
    init(term: TerminalView,dismiss: Bool) {
        self.term = term; self.dismiss = dismiss
        super.init(frame:.zero)
        isBordered = false
        focusRingType = .exterior
        title = dismiss ? "" : L("预览 Markdown")
        font = .systemFont(ofSize:11.5,weight:.semibold)
        wantsLayer = true
        layer?.cornerRadius = intrinsicContentSize.height/2
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],
                                       owner:self,userInfo:nil))
    }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize: NSSize {
        if dismiss { return NSSize(width:20,height:20) }
        let text = (title as NSString).size(withAttributes:[.font:font!])
        return NSSize(width:ceil(text.width)+31,height:max(14,ceil(text.height))+6)
    }
    override func mouseEntered(with event:NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event:NSEvent) { hovered = false; needsDisplay = true }
    override func draw(_ dirtyRect:NSRect) {
        guard let theme = term?.theme else { return }
        if hovered {
            (dismiss ? theme.border.withAlpha(0.75) : Theme.blue.withAlpha(0.18)).color.setFill()
            NSBezierPath(roundedRect:bounds,xRadius:bounds.height/2,yRadius:bounds.height/2).fill()
        }
        let bright = theme.ansi[15].color
        let icon = hbIcon(dismiss ? "x" : "file",size:13,
                          tint:dismiss ? (hovered ? bright : theme.muted.color) : theme.ansi[6].color)
        icon.draw(in:NSRect(x:dismiss ? bounds.midX-6.5 : 6,y:bounds.midY-6.5,width:13,height:13))
        if !dismiss {
            let attributes: [NSAttributedString.Key:Any] = [.font:font!, .foregroundColor:bright]
            let height = (title as NSString).size(withAttributes:attributes).height
            (title as NSString).draw(at:NSPoint(x:25,y:bounds.midY-height/2),withAttributes:attributes)
        }
    }
}
