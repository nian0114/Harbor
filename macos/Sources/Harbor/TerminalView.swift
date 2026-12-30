import AppKit
import CHarbor
import HarborKit
import QuartzCore

/// hb_cell 的 Swift 快照（绘制时不再持 vt 锁）。
struct VCell {
    var chars: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)
    var width: UInt8
    var attrs: UInt16
    var fg: Theme.RGBA
    var bg: Theme.RGBA
    var hyperlink: UInt32 = 0

}

/// 一行的已布局内容：背景 run 矩形 + 文本 run（CTLine）。
struct RowLayout {
    struct TextSpan {
        var text: String
        var column: Int
        var cells: Int
        var line: CTLine
        var x: CGFloat
        var scaleX: CGFloat
        var scaleY: CGFloat
        var baselineOffset: CGFloat
    }
    struct Run {
        var x: CGFloat
        var spans: [TextSpan]
        var text: NSAttributedString
        var underline: Int   // 0 none 1 single 2 double 3 curly
        var strike: Bool
        var color: Theme.RGBA
        var bgRect: CGRect
        var hasBG: Bool
        var bgColor: Theme.RGBA
    }
    var runs: [Run]
    var hash: Int
}

final class TerminalView: ScopedToolTipView, NSTextInputClient {
    var switchSequence: UInt64 = 0
    var fontName = TerminalPreferences.defaultFont { didSet { if oldValue != fontName { rebuildFont(); fitNotify() } } }
    var fontSize = TerminalPreferences.defaultSize { didSet { if oldValue != fontSize { rebuildFont(); fitNotify() } } }
    var lineHeight = TerminalPreferences.defaultLineHeight { didSet { if oldValue != lineHeight { rebuildFont(); fitNotify() } } }
    var cursorStyle = 1 { didSet { if oldValue != cursorStyle { needsDisplay = true } } }
    var ligatures = false { didSet { if oldValue != ligatures { invalidateLayout();poke();needsDisplay=true } } }
    var backgroundOpacity:CGFloat = 1 { didSet {
        backgroundOpacity = backgroundOpacity.isFinite ? min(1,max(0.4,backgroundOpacity)) : 1
        if oldValue != backgroundOpacity {
            updateSurfaceBackground();poke();needsDisplay=true
            NotificationCenter.default.post(name:Self.nTheme,object:self)
            (window as? MainWindow)?.updateTerminalTransparency()
        }
    } }
    var terminalBackground:Theme.RGBA { var color=theme.bg;color.a *= Double(backgroundOpacity);return color }
    var theme = TermTheme.for("harbor") { didSet {
        guard oldValue != theme else { return }
        updateSurfaceBackground()
        invalidateLayout(); needsDisplay = true; onThemeChange?()
        NotificationCenter.default.post(name: Self.nTheme, object: self) } }
    /// 主题变更回调（FindBar 重取色用；linux 走 CSS var 自动更新）。
    var onThemeChange: (() -> Void)?
    /// 主题变更广播（Workspace chrome 等多观察者用）。
    static let nTheme = Notification.Name("hb.term.theme")
    static let nFind = Notification.Name("hb.term.find")
    var padX: CGFloat = 16, padY: CGFloat = 14
    var optionIsMeta = false
    var session: Session? {
        willSet { if newValue !== session { endHistoryDrag(); resetTerminalFocus() } }
        didSet { if oldValue !== session {
            toolTip = nil
            accessibilityCache = nil; findRequestRevision &+= 1; findGen = .max
            snapshotGeneration = nil;linkPress=nil;linkGesture=false;mouseButtons.removeAll();mouseVT=nil;completion.reset()
            lastGrid = (0, 0); fitNotify()
            updateTerminalFocus()
        } }
    }
    var autocompleteEnabled=false { didSet {
        guard oldValue != autocompleteEnabled else { return }
        completion.invalidate();poke()
        if autocompleteEnabled { _ = TerminalCompletionHistory.shared }
    } }
    private var completion=TerminalCompletionInput()
    private var completionObserver:NSObjectProtocol?
    /// Require the shell's actual echoed edit line to agree with the locally
    /// tracked input. Navigation, password prompts and external writes fail closed.
    var completionSuffix:String? {
        guard autocompleteEnabled,!isPreview,extVt == nil,offlineInput == nil,
              scrollOff == 0,!findActive,!hasMarkedText(),let session,session.alive,
              let prefix=hb_session_input_prefix(session.sess) else { return nil }
        defer { free(prefix) }
        guard String(cString:prefix) == completion.prefix else { return nil }
        return completion.suggestion(history:TerminalCompletionHistory.shared.entries,commands:session.commandHints)
    }
    private func completionPaint() -> TerminalPaint? {
        guard curVis,curRow >= 0,curRow < gridRows,curCol >= 0,curCol < gridCols,
              let suffix=completionSuffix,let vt else { return nil }
        hb_vt_lock(vt);let generation=hb_vt_generation(vt);hb_vt_unlock(vt)
        guard generation == snapshotGeneration else { return nil }
        var color=theme.dim;color.a=0.55
        let line=CTLineCreateWithAttributedString(NSAttributedString(string:suffix,attributes:[.font:font,.foregroundColor:color.color]))
        let rect=CGRect(x:geom.cellRect(row:Int(curRow),col:Int(curCol),width:1).minX,
                        y:geom.cellRect(row:Int(curRow),col:0,width:1).minY,
                        width:CGFloat(gridCols-Int(curCol))*geom.cellW,height:geom.cellH)
        return .text(line,CGPoint(x:rect.minX,y:geom.baselineY(row:Int(curRow))),CGPoint(x:1,y:1),rect,color)
    }
    /// FR-12 viewer：外部 vt（与 session 模式互斥，对齐 ext_vt）。
    /// vt 由 ShareService.PeerCtx 拥有 —— 释放前必须 setExternal(nil)
    /// （对齐 hb_share_page_dispose 先摘 vt 再 release_peer）。
    var extVt: OpaquePointer? {
        willSet { if newValue != extVt { endHistoryDrag(); resetTerminalFocus(); accessibilityCache = nil } }
        didSet { toolTip = nil;findRequestRevision &+= 1; findGen = .max; snapshotGeneration = nil;linkPress=nil;linkGesture=false;mouseButtons.removeAll();mouseVT=nil;updateTerminalFocus() }
    }
    /// ext 模式下 false=只读：可打印输入走 onDeadInput，其余丢弃
    /// （对齐 ext_writable + dead-input）。
    var extWritable = false {
        willSet { if !newValue { resetTerminalFocus() } }
        didSet { updateTerminalFocus() }
    }
    var onDeadInput: ((String) -> Void)?
    var offlineInput: ((MirrorEv) -> Void)?
    var onSizeChange: ((Int, Int) -> Void)? {
        didSet { lastGrid = (0, 0); fitNotify() }
    }
    /// 广播输入镜像（Workspace）：用户输入在发给自己 session 之外，
    /// 经此回调转发给其它 pane（对齐 hb_terminal_set_input_mirror）。
    var inputMirror: ((MirrorEv) -> Void)?
    /// 点击终端 → 工作区聚焦本 pane。
    var onFocusRequest: (() -> Void)?
    /// Esc 且 find 开着 → 先关 find（由 FindBar/Workspace 处理），
    /// 不传给 session（对齐 linux Esc-first）。
    var onFindClose: (() -> Void)?
    var onCommandSubmit: ((String) -> Void)?
    var onMarkdownPath: ((String) -> Void)?
    private var localDropPreview: FileDropPreview?
    var onFilesHover: (([URL],NSPoint,Bool) -> Bool)?
    var onFilesDrop: (([URL],NSPoint,Bool) -> Bool)?
    var onFilesExit: (() -> Void)?
    var openLink:(URL)->Bool = { NSWorkspace.shared.open($0) }
    private struct LinkPress {
        let vt:OpaquePointer,url:URL
        weak var window:NSWindow?
    }
    private var linkPress:LinkPress?
    private var linkGesture=false
    private var mouseButtons:Set<Int32> = []
    private var mouseVT:OpaquePointer?
    private var linkTracking:NSTrackingArea?

    // ---- 查找状态（对齐 linux hb-terminal.c find_*） ----
    /// 命中按绝对行存（abs = total_pushed + vt_row），新输出推入
    /// scrollback 时行号稳定；recompute 靠 vt generation 变化驱动。
    private(set) var findActive = false
    private var findNeedle = ""
    private(set) var findError: String?
    private var findMs: [(abs: Int64, col: Int, len: Int)] = []
    private var findCur = -1
    private var findGen: UInt64 = 0
    private var findRequestRevision: UInt64 = 0
    private var findInFlight = false
    private var findRefreshWork: DispatchWorkItem?
    private var totalPushed: Int64 = 0
    private var findHash = 0

    /// 渲染/输入统一入口：ext_vt 优先，否则 session vt
    /// （对齐 hb-terminal term_vt()）。
    var vt: OpaquePointer? { extVt ?? session?.vt }
    /// Read-only peers still receive printable-input feedback, while ended
    /// local/SSH sessions must not send or broadcast any input.
    private var acceptsInput: Bool { offlineInput != nil || extVt != nil || session?.alive == true }
    private var canWriteInput: Bool {
        guard offlineInput == nil else { return false }
        return extVt != nil ? extWritable : session?.alive == true
    }
    private func mirrorInput(_ event: MirrorEv) {
        if canWriteInput { inputMirror?(event) }
    }
    /// 单元格像素（share viewer letterbox 用）。
    func cellSizePx() -> NSSize { NSSize(width: geom.cellW,
                                         height: geom.cellH) }

    private var geom = CellGeom(cellW: 8, cellH: 16, padX: 12, padY: 10,
                                baseline: 13)
    private var font: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular)
    private var boldFont: NSFont?
    private var italicFont: NSFont?

    private(set) var scrollOff = 0 { didSet { if scrollOff != oldValue { toolTip = nil } } }
    private var scrollPixels: CGFloat = 0

    struct SelPt: Equatable { var row: Int; var col: Int }
    // Selection columns are boundaries: the upper endpoint is exclusive,
    // matching hb_vt_get_text and accessibility text ranges.
    var selAnchor: SelPt?
    var selCaret: SelPt?
    var blockSel = false
    private var hasSel: Bool { selAnchor != nil && selAnchor != selCaret }
    private enum SelectionUnit { case character, word, line }
    private var selectionUnit = SelectionUnit.character
    private var selectionOrigin: (start:SelPt,end:SelPt)?
    private var wordSelectionCache: (vt:OpaquePointer,generation:UInt64,row:Int,words:TerminalWordSelection)?

    private var markedText = NSMutableAttributedString()
    private var markedRng = NSRange(location: NSNotFound, length: 0)

    // 快照：主线程只在短临界区内复制 vt 格子。
    private var grid: [[VCell]] = []
    private var nativeCells: [hb_cell] = []
    private var snapshotGeneration: UInt64?
    private var snapshotOffset = -1, snapshotRows = -1, snapshotCols = -1
    private(set) var snapshotCopies: UInt64 = 0
    private(set) var rowLayoutBuilds: UInt64 = 0
    private(set) var submittedFrames: UInt64 = 0
    private var gridRows = 0, gridCols = 0
    private var curRow: Int32 = 0, curCol: Int32 = 0
    private var curVis = false, curShape: Int32 = 1
    private var sbCount = 0
    private var rowLayouts: [Int: RowLayout] = [:]   // visRow → layout（含 hash）
    private var layoutGen = 0

    private var dirty = true
    private var displayClock: TerminalDisplayClock?
    private var displayObservers: [NSObjectProtocol] = []
    private var displayVisible: Bool { window?.isVisible == true && window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor }
    private let metalRenderer = TerminalMetalRenderer()
    private var metalSurface: CAMetalLayer?
    private var displayTicks: UInt64 = 0
    private var drawAttempts: UInt64 = 0
    private var rowHashes: [Int] = []
    var renderBackend: String { metalRenderer == nil ? "CoreText/CGContext" : "Metal glyph atlas" }
    var renderDeviceName: String? { metalRenderer?.deviceName }
    var frameStatistics: TerminalFrameStatistics? { metalRenderer?.statistics }
    private var blinkTimer: Timer?
    private var accessibilityTimer: Timer?
    private var accessibilityLastText = ""
    private var accessibilityCache: (vt: OpaquePointer, rows: Int, offset: Int, screen: TerminalAccessibleScreen)?
    private var cursorOn = true
    let isPreview: Bool
    var cursorBlinkPeriod: TimeInterval { isPreview ? 1.1 : 1.06 }
    private var bellTimer: Timer?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var reportedTerminalFocus: Bool?
    /// Focus reports are protocol input, not keystrokes: going away must not
    /// rearm completion monitoring or restart its task-duration timer.
    private func reportTerminalFocus(_ focused: Bool) {
        guard !isPreview, offlineInput == nil, let vt,
              extVt == nil ? session?.alive == true : extWritable else { return }
        guard reportedTerminalFocus != focused else { return }
        PageSwitchTrace.measure("FocusReport") { hb_vt_focus(vt, focused) }
        reportedTerminalFocus = focused
    }
    private func resetTerminalFocus() {
        if reportedTerminalFocus == true { reportTerminalFocus(false) }
        reportedTerminalFocus = nil
    }
    func updateTerminalFocus(applicationActive: Bool = NSApp?.isActive == true) {
        reportTerminalFocus(applicationActive && window?.isKeyWindow == true &&
                            window?.firstResponder === self && !isHiddenOrHasHiddenAncestor)
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        // AppKit may not have assigned window.firstResponder until this returns.
        if accepted {
            reportTerminalFocus(NSApp?.isActive == true && window?.isKeyWindow == true && !isHiddenOrHasHiddenAncestor)
        }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { endHistoryDrag(); reportTerminalFocus(false) }
        return accepted
    }

    init(preview: Bool = false) {
        isPreview = preview
        super.init(frame: .zero)
        // Panes can be inserted without another window settings pass.
        onSizeChange = { [weak self] rows, cols in
            guard let session = self?.session?.sess else { return }
            hb_session_resize(session, Int32(rows), Int32(cols))
        }
        if !isPreview { registerForDraggedTypes([.fileURL]) }
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if let metalRenderer {
            let surface = CAMetalLayer(); metalRenderer.configure(surface)
            surface.name = "harbor.terminal.metal"; metalSurface = surface
            layer?.addSublayer(surface)
        }
        completionObserver=NotificationCenter.default.addObserver(forName:.hbCompletionCandidates,object:nil,queue:.main) { [weak self] note in
            guard let self,note.object == nil || (note.object as? Session) === self.session else { return };self.poke()
        }
        updateSurfaceBackground()
        rebuildFont()
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel(L("终端命令输入"))
        setAccessibilityIdentifier("terminal-input")
        // Terminal.app's default cursor is steady. Only the appearance sample
        // animates; an idle session must not redraw continuously for a caret.
        if isPreview { blinkTimer = Timer.scheduledTimer(withTimeInterval: cursorBlinkPeriod/2,
                                        repeats: true) { [weak self] _ in
            guard let self, self.displayVisible else { return }
            self.cursorOn.toggle()
            self.dirty = true
            self.needsDisplay = true
        } }
    }
    required init?(coder: NSCoder) { nil }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isPreview ? .arrow : .iBeam)
        guard !isPreview,NSEvent.modifierFlags.contains(.command) else { return }
        snapshot()
        for (row,cells) in grid.enumerated() {
            for (col,cell) in cells.enumerated() where cell.hyperlink != 0 {
                addCursorRect(geom.cellRect(row:row,col:col,width:1),cursor:.pointingHand)
            }
        }
    }
    override func flagsChanged(with event:NSEvent) { window?.invalidateCursorRects(for:self) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let linkTracking { removeTrackingArea(linkTracking) }
        let tracking=NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited],owner:self)
        addTrackingArea(tracking);linkTracking=tracking
    }
    override func mouseMoved(with event:NSEvent) {
        if reportsMouse(event), let vt, hb_vt_mouse_mode(vt) == 3 {
            sendMouse(convert(event.locationInWindow, from:nil), button:0, pressed:false, mods:event.modifierFlags)
        }
        guard !isPreview,!isHiddenOrHasHiddenAncestor,!linkGesture,event.window === window,window?.isVisible == true else { toolTip = nil;return }
        toolTip = linkHint(at:convert(event.locationInWindow,from:nil))
    }
    override func mouseExited(with event:NSEvent) { toolTip=nil }
    private func linkHint(at point:NSPoint) -> String? {
        hyperlink(at:point).map { url in
            if url.scheme == "harbor-markdown",let path = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value {
                return L("按住 ⌘ 点击预览 Markdown") + "\n" + path
            }
            return L("按住 ⌘ 点击打开链接") + "\n" + url.absoluteString
        }
    }
    override func scopedToolTipText(at point:NSPoint) -> String? {
        // Output can replace the hovered cell before AppKit's delayed query,
        // even before the next redraw/hover event has refreshed the hint.
        guard let current = linkHint(at:point),current == toolTip else { return nil }
        return current
    }
    func hyperlink(at point:NSPoint) -> URL? {
        guard let vt,point.x >= padX,point.y >= padY else { return nil }
        let (row,col)=geom.cellAt(point)
        guard row >= 0,row < rows(),col >= 0,col < cols() else { return nil }
        hb_vt_lock(vt);defer { hb_vt_unlock(vt) }
        if let uri=hb_vt_hyperlink(vt,Int32(row-scrollOff),Int32(col)) { return TerminalLink.url(String(cString:uri)) }
        guard onMarkdownPath != nil else { return nil }
        var words:[(start:Int,end:Int,text:String)] = [],start = 0,word = ""
        for column in 0..<cols() {
            var cell = hb_cell()
            guard hb_vt_get_cell(vt,Int32(row-scrollOff),Int32(column),&cell),cell.width > 0 else { continue }
            let text = [cell.chars.0,cell.chars.1,cell.chars.2,cell.chars.3,cell.chars.4,cell.chars.5].filter { $0 != 0 }.compactMap(UnicodeScalar.init).map(String.init).joined()
            if text.isEmpty || text.allSatisfy(\.isWhitespace) {
                if !word.isEmpty { words.append((start,column,word)); word = "" }
            } else { if word.isEmpty { start = column }; word += text }
        }
        if !word.isEmpty { words.append((start,cols(),word)) }
        guard let hit = words.first(where:{ $0.start <= col && col < $0.end }) else { return nil }
        let path = hit.text.trimmingCharacters(in:CharacterSet(charactersIn:"\"'`()[]{}:,;"))
        guard MarkdownDocument.isMarkdownPath(path) else { return nil }
        var components = URLComponents(); components.scheme = "harbor-markdown"; components.host = "preview"
        components.queryItems = [.init(name:"path",value:path)]
        return components.url
    }
    deinit { if let completionObserver { NotificationCenter.default.removeObserver(completionObserver) };blinkTimer?.invalidate(); displayClock?.stop(); accessibilityTimer?.invalidate(); bellTimer?.invalidate()
        displayObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func rebuildFont() {
        font = TerminalPreferences.resolvedFont(fontName,size:fontSize)
        let fd = font.fontDescriptor
        boldFont = NSFont(descriptor: fd.withSymbolicTraits(.bold),
                          size: fontSize) ?? font
        italicFont = NSFont(descriptor: fd.withSymbolicTraits(.italic),
                            size: fontSize) ?? font
        var w = font.advancement(forGlyph: font.glyph(withName: "M")).width
        if w <= 0 {
            w = ("M" as NSString).size(withAttributes: [.font: font]).width
        }
        // Unitless CSS line-height multiplies the requested font size, not
        // the font's typographic height. Keep fractional pitch so 13×1.5 is
        // 19.5pt on both displays; all VT hit-testing shares this geometry.
        let ch = max(1, fontSize * lineHeight)
        geom = CellGeom(cellW: max(1, w), cellH: ch,
                        padX: padX, padY: padY,
                        baseline: font.ascender
                            + (ch - (font.ascender - font.descender)) / 2)
        invalidateLayout()
        needsDisplay = true
    }
    private func invalidateLayout() {
        toolTip = nil
        rowLayouts.removeAll(); layoutGen &+= 1; snapshotGeneration = nil
    }

    func rows() -> Int { geom.rows(in: bounds.height) }
    func cols() -> Int { geom.cols(in: bounds.width) }

    /// Rendering clamps to one cell even before Auto Layout has measured the
    /// view. That placeholder must never become a real PTY/SSH window size.
    private var measuredGrid: (rows:Int, cols:Int)? {
        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width >= 2*geom.padX+geom.cellW,
              bounds.height >= 2*geom.padY+geom.cellH else { return nil }
        return (rows(), cols())
    }
    private var lastMeasuredGrid: (rows:Int, cols:Int)?
    func sessionGrid() -> (rows:Int, cols:Int) {
        if let grid = measuredGrid { lastMeasuredGrid = grid; return grid }
        return lastMeasuredGrid ?? (24, 80)
    }

    #if DEBUG
    var appearanceInfo: [String: Any] {
        ["requestedFont": fontName, "resolvedFont": font.fontName,
         "fontSize": fontSize, "lineHeight": lineHeight,
         "naturalFontHeight": font.ascender-font.descender+font.leading,
         "cellWidth": geom.cellW, "cellHeight": geom.cellH,
         "rows": rows(), "cols": cols(), "isPreview": isPreview,
         "readOnly": session == nil && !extWritable,
         "sessionID": session?.inputIdentity.uuidString ?? "",
         "cursorBlinkPeriod": cursorBlinkPeriod, "cursorOn": cursorOn,
         "ligatures":ligatures,"backgroundOpacity":backgroundOpacity,
         "theme": theme.id, "renderer": renderBackend, "snapshotCopies": snapshotCopies, "layoutGeneration": layoutGen]
    }
    func renderedRow(_ row: Int) -> RowLayout? {
        snapshot()
        guard grid.indices.contains(row) else { return nil }
        return layoutRow(grid[row],visRow:row,hash:0)
    }
    var visualInfo: [String: Any] {
        snapshot()
        func color(_ c: Theme.RGBA) -> [Double] { [c.r,c.g,c.b,c.a] }
        let visible = min(gridRows,rows())
        let thumb = Self.scrollThumbRect(in:bounds,padding:padY,visibleRows:visible,scrollback:sbCount,offset:scrollOff)
        return ["paddingX":padX,"paddingY":padY,"defaultForeground":color(theme.fg),
                "semanticDim":color(theme.dim),"ansiDimFactor":0.55,
                "scrollback":sbCount,"scrollOffset":scrollOff,
                "thumbSlot":thumb.map { NSStringFromRect($0) } ?? "",
                "thumbPaint":thumb.map { NSStringFromRect($0.insetBy(dx:2,dy:2)) } ?? "",
                "thumbColor":color(theme.border),"thumbOuterRadius":5,"thumbInnerRadius":3,
                "findCount":findMs.count,"findCurrent":findCur+1,
                "findAll":color(TerminalFindStyle.all),"findCurrentColor":color(TerminalFindStyle.current),
                "findOutline":color(TerminalFindStyle.outline),"findOutlineWidth":1,"findRadius":3,
                "dimCells":grid.flatMap { $0 }.filter { $0.attrs & UInt16(HB_ATTR_DIM) != 0 }.count,
                "renderedRuns":(0..<visible).flatMap { row -> [[String:Any]] in
                    guard grid.indices.contains(row) else { return [] }
                    return layoutRow(grid[row],visRow:row,hash:0).runs.filter { !$0.text.string.trimmingCharacters(in:.whitespaces).isEmpty }.map {
                        ["row":row,"text":$0.text.string,"foreground":color($0.color),"background":color($0.bgColor),
                         "spans":$0.spans.map { ["text":$0.text,"column":$0.column,"cells":$0.cells,"x":$0.x,"scaleX":$0.scaleX,"scaleY":$0.scaleY,"baselineOffset":$0.baselineOffset] as [String:Any] }]
                    }
                },
                "findTransitionMs":0,"matchingRows":(0..<visible).compactMap { row -> [String:Any]? in
                    let state = findRowState(row)
                    guard state != 0 else { return nil }
                    return ["row":row,"state":state,"rect":NSStringFromRect(findRowRect(row))]
                }]
    }
    func gridInfo() -> String {
        snapshot()
        var out = "rows=\(gridRows) cols=\(gridCols) scrollOff=\(scrollOff) sb=\(sbCount) grid=\(grid.count) cur=(\(curRow),\(curCol))\n"
        for (i, line) in grid.enumerated() {
            let n = line.filter { $0.chars.0 != 0 && $0.chars.0 != 32 }.count
            let txt = line.prefix(20).map { c -> Character in
                c.chars.0 == 0 ? " " : (UnicodeScalar(c.chars.0).map(Character.init) ?? "?") }
            out += "row \(i): nonblank=\(n) '\(String(txt))'\n"
        }
        out += "--- layouts ---\n"
        for (i, line) in grid.enumerated() {
            let lay = layoutRow(line, visRow: i, hash: 0)
            let descr = lay.runs.map {
                "x=\(Int($0.x)) cells=\(Int($0.bgRect.width/geom.cellW)) bg=\($0.hasBG ? 1:0)"
            }.joined(separator: "; ")
            out += "row \(i): runs=\(lay.runs.count) baseY=\(geom.baselineY(row: i)) [\(descr)]\n"
        }
        return out
    }
    #endif

    // ---- 事件 → 合流重绘 ----
    func poke() {
        if toolTip != nil { toolTip = nil }
        dirty = true
        scheduleAccessibilityUpdate()
        guard displayVisible, displayClock == nil else { return }
        displayClock = TerminalDisplayClock(view: self) { [weak self] in
            guard let self else { return }
            self.displayTicks += 1
            guard self.dirty, self.displayVisible else { self.stopRedraw(); return }
            if self.metalRenderer != nil {
                self.dirty = !self.drawMetal()
            } else { self.dirty = false; self.needsDisplay = true }
        }
    }
    private func stopRedraw() { displayClock?.stop(); displayClock = nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); if window == nil { endHistoryDrag(); endFileDrag() }
        toolTip = nil;stopRedraw(); cancelAccessibilityUpdate(); layoutMetalSurface()
        displayObservers.forEach { NotificationCenter.default.removeObserver($0) }; displayObservers.removeAll()
        if let window {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                displayObservers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in
                    if name == NSWindow.didResignKeyNotification { self?.endHistoryDrag(); self?.reportTerminalFocus(false) }
                    else { self?.updateTerminalFocus() }
                })
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                displayObservers.append(NotificationCenter.default.addObserver(forName:name,object:NSApp,queue:.main) { [weak self] _ in
                    self?.updateTerminalFocus(applicationActive: name == NSApplication.didBecomeActiveNotification)
                })
            }
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification] {
                displayObservers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in
                    guard let self else { return }; self.stopRedraw(); self.poke(); self.needsDisplay = true
                })
            }
            poke(); needsDisplay = true
        }
        updateTerminalFocus()
    }
    override func viewDidHide() { super.viewDidHide();endHistoryDrag();endFileDrag();toolTip = nil;stopRedraw(); cancelAccessibilityUpdate();linkPress=nil;linkGesture=false;reportTerminalFocus(false) }
    override func viewDidUnhide() { super.viewDidUnhide(); updateTerminalFocus();poke(); needsDisplay = true }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties(); layoutMetalSurface(); stopRedraw(); poke(); needsDisplay = true
    }
    override func layout() { super.layout(); layoutMetalSurface() }
    private func layoutMetalSurface() {
        guard let metalSurface, let layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if metalSurface.superlayer !== layer { layer.addSublayer(metalSurface) }
        metalSurface.frame = bounds
        let scale = window?.backingScaleFactor ?? 1
        metalSurface.contentsScale = scale
        metalSurface.drawableSize = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
        CATransaction.commit()
    }
    private func updateSurfaceBackground() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let translucent=backgroundOpacity < 1
        // One background composition: GPU text has a transparent clear over
        // the root background; CPU text paints its background into the bitmap.
        layer?.backgroundColor = (translucent && metalRenderer == nil ? NSColor.clear : terminalBackground.color).cgColor
        metalSurface?.backgroundColor = (translucent ? NSColor.clear : theme.bg.color).cgColor
        metalSurface?.isOpaque = !translucent
        CATransaction.commit()
    }
    var presentationDiagnostics: [String: Any] {
        ["windowVisible":window?.isVisible ?? false,"windowOcclusion":window?.occlusionState.rawValue ?? 0,
         "hidden":isHiddenOrHasHiddenAncestor,"displayVisible":displayVisible,
         "bounds":NSStringFromRect(bounds),"visibleRect":NSStringFromRect(visibleRect),
         "hasMetalSurface":metalSurface != nil,"surfaceAttached":metalSurface?.superlayer === layer,
         "displayTicks":displayTicks,"drawAttempts":drawAttempts,"submittedFrames":submittedFrames,
         "presentation":frameStatistics?.snapshot(targetHz:Double(window?.screen?.maximumFramesPerSecond ?? 60)) ?? [:],
         "renderer":metalRenderer?.presentationDiagnostics ?? [:]]
    }
    override var wantsUpdateLayer: Bool { metalRenderer != nil }
    override func updateLayer() { if !drawMetal() { poke() } }
    @discardableResult private func drawMetal() -> Bool {
        drawAttempts += 1
        guard let metalRenderer, let layer = metalSurface,
              displayVisible else { return false }
        let serial = submittedFrames+1
        let background=backgroundOpacity < 1 ? Theme.RGBA(r:0,g:0,b:0,a:0) : theme.bg
        let submitted = metalRenderer.draw(metalPaints(), background: background, size: bounds.size,
            scale: window?.backingScaleFactor ?? 1, layer: layer, serial:serial, switchSequence:switchSequence)
        if submitted { submittedFrames = serial }
        return submitted
    }
    /// Same grid geometry and CoreText shaping as bitmap/CPU rendering.
    func metalImage(scale: CGFloat = 1) -> CGImage? {
        metalRenderer?.image(metalPaints(), background: terminalBackground, size: bounds.size, scale: scale)
    }
    func bell() {
        // Readline emits BEL for failed/ambiguous completion. Keep its visual
        // acknowledgement at the edge rather than flashing the whole output.
        bellTimer?.invalidate()
        let timer = Timer(timeInterval: 0.18, repeats: false) { [weak self] _ in
            self?.bellTimer = nil
            self?.needsDisplay = true
        }
        bellTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let previous = bounds.size
        super.setFrameSize(newSize)
        guard bounds.size != previous else { return }
        layoutMetalSurface(); invalidateLayout(); fitNotify()
        // onSetNeedsDisplay keeps idle terminals asleep across native resizes.
        // Request a fresh viewport even when the PTY emits no output; otherwise
        // Core Animation stretches the previous drawable until the next click.
        needsDisplay = true
        if bounds.width > 0, bounds.height > 0 { poke() }
    }
    private var lastGrid = (0, 0)
    private var fitPending = false
    private func fitNotify() {
        guard !fitPending else { return }
        fitPending = true
        // Split/reparent/font layout can produce several intermediate frames.
        // Read the current geometry once that synchronous layout has settled;
        // do not capture a transient size or an obsolete session callback.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitPending = false
            guard let grid = self.measuredGrid else { return }
            self.lastMeasuredGrid = grid
            guard let notify = self.onSizeChange, grid != self.lastGrid else { return }
            self.lastGrid = grid
            notify(grid.rows, grid.cols)
        }
    }

    // ---- vt 快照（锁内只做 memcpy）----
    private func snapshot() {
        guard let vt = self.vt else { return }
        let span = PageSwitchTrace.begin("TerminalSnapshot"); defer { span.end() }
        let oldFindCounts = findCounts()
        let t0 = ProcessInfo.processInfo.systemUptime
        PageSwitchTrace.measure("VTLockWait") { hb_vt_lock(vt) }
        var vr: Int32 = 0, vc: Int32 = 0
        hb_vt_size(vt, &vr, &vc)
        sbCount = Int(hb_vt_scrollback_count(vt))
        scrollOff = min(scrollOff, sbCount)
        totalPushed = Int64(hb_vt_total_pushed(vt))
        let gen = hb_vt_generation(vt)
        // Rendering consumes the last published result. A full history scan
        // must never run under this visible-frame VT lock.
        if findActive && !findNeedle.isEmpty && gen != findGen { scheduleFindRefresh() }
        var v = false, b = false
        hb_vt_cursor(vt, &curRow, &curCol, &v, &b, &curShape)
        curVis = v
        gridRows = Int(vr); gridCols = Int(vc)
        let visRows = min(gridRows, rows())
        if snapshotGeneration == gen, snapshotOffset == scrollOff,
           snapshotRows == visRows, snapshotCols == gridCols {
            hb_vt_unlock(vt); return
        }
        let count = visRows * gridCols
        if nativeCells.count != count { nativeCells = [hb_cell](repeating: hb_cell(), count: count) }
        let copied = nativeCells.withUnsafeMutableBufferPointer {
            hb_vt_copy_cells(vt, Int32(-scrollOff), Int32(visRows), Int32(gridCols), $0.baseAddress, $0.count)
        }
        hb_vt_unlock(vt)
        guard copied else { return }
        if grid.count != visRows {
            grid = (0..<visRows).map { _ in [VCell](repeating: VCell(chars:(0,0,0,0,0,0),width:1,attrs:0,fg:theme.fg,bg:theme.bg), count:gridCols) }
        }
        for row in 0..<visRows {
            if grid[row].count != gridCols { grid[row] = [VCell](repeating:VCell(chars:(0,0,0,0,0,0),width:1,attrs:0,fg:theme.fg,bg:theme.bg),count:gridCols) }
            for col in 0..<gridCols {
                let cell = nativeCells[row * gridCols + col]
                grid[row][col] = VCell(chars:cell.chars,width:cell.width,attrs:cell.attrs,
                    fg:theme.color(cell.fg.type,idx:cell.fg.idx,r:cell.fg.r,g:cell.fg.g,b:cell.fg.b,def:theme.fg),
                    bg:theme.color(cell.bg.type,idx:cell.bg.idx,r:cell.bg.r,g:cell.bg.g,b:cell.bg.b,def:theme.bg),hyperlink:cell.hyperlink)
            }
        }
        snapshotGeneration = gen; snapshotOffset = scrollOff; snapshotRows = visRows; snapshotCols = gridCols
        snapshotCopies += 1
        rowHashes = grid.map(hashRow)
        if findCounts() != oldFindCounts {
            // The VT may gain/lose matching rows without another field edit.
            // Notify after painting, outside the VT lock and current draw pass.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name:Self.nFind,object:self)
            }
        }
        _ = t0
    }

    // ---- 查找 API（FindBar 调用；对齐 hb_terminal_find_*） ----

    private func scheduleFindRefresh() {
        guard findRefreshWork == nil, !findInFlight else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.findRefreshWork = nil
            self.requestFindRefresh()
        }
        findRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func requestFindRefresh() {
        guard findActive, !findNeedle.isEmpty, !findInFlight, let source = vt,
              let snapshot = TerminalSearchSnapshot(vt: source) else { return }
        let revision = findRequestRevision, query = findNeedle
        let keep = findCur >= 0 ? findMs[findCur].abs : -1
        if snapshot.info.rows <= 256 {
            installFind(snapshot.matches(query), snapshot: snapshot, source: source, keep: keep)
            return
        }
        findInFlight = true
        TerminalSearchSnapshot.queue.async { [weak self] in
            let matches = snapshot.matches(query)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.findInFlight = false
                guard self.findActive, !self.findNeedle.isEmpty else { return }
                if self.findRequestRevision == revision, self.vt == source {
                    self.installFind(matches, snapshot: snapshot, source: source, keep: keep)
                } else { self.requestFindRefresh() }
            }
        }
    }

    private func installFind(_ matches: [TerminalSearchSnapshot.Hit], snapshot: TerminalSearchSnapshot,
                             source: OpaquePointer, keep: Int64) {
        // Reconnect/seek/clear can retire old rows while the immutable search
        // runs. Filter evicted anchors and reject a resized or alternate screen.
        hb_vt_lock(source)
        var nativeRows: Int32 = 0, nativeCols: Int32 = 0
        hb_vt_size(source, &nativeRows, &nativeCols)
        totalPushed = Int64(hb_vt_total_pushed(source))
        sbCount = Int(hb_vt_scrollback_count(source))
        let compatible = nativeCols == snapshot.info.cols && hb_vt_altscreen(source) == snapshot.info.altscreen
        hb_vt_unlock(source)
        guard compatible else { scheduleFindRefresh(); return }
        findGen = snapshot.info.generation
        findMs = matches.filter { $0.abs >= totalPushed - Int64(sbCount) && $0.abs < totalPushed + Int64(nativeRows) }
        findCur = findMs.isEmpty ? -1 : min(findMs.firstIndex { $0.abs >= keep } ?? (findMs.count - 1), findMs.count - 1)
        if findCur >= 0 { findScrollCur() }
        findHash &+= 1
        poke(); needsDisplay = true
        NotificationCenter.default.post(name: Self.nFind, object: self)
    }

    /// 设置/更新 needle；返回命中总数。空串 = 关。
    @discardableResult
    func findSet(_ needle: String) -> Int {
        findActive = true
        let query = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Core accepts at most 256 Unicode scalars. Never silently search a
        // prefix and report it as a match for a longer query.
        findError = query.unicodeScalars.count > 256 ? L("查询最多 256 个 Unicode 码点") : nil
        findNeedle = findError == nil ? query : ""
        findMs = []; findCur = -1
        findRequestRevision &+= 1
        findGen = .max
        findRefreshWork?.cancel(); findRefreshWork = nil
        requestFindRefresh()
        if !findMs.isEmpty { findScrollCur() }
        findHash &+= 1
        needsDisplay = true
        return findMs.count
    }

    /// dir>=0 下一个 / dir<0 上一个，循环；返回 1-based 当前序号（0=无）。
    @discardableResult
    func findStep(_ dir: Int) -> Int {
        guard !findMs.isEmpty else { return 0 }
        findCur = (findCur + (dir >= 0 ? 1 : -1) + findMs.count)
                  % findMs.count
        findScrollCur()
        findHash &+= 1
        needsDisplay = true
        return findCur + 1
    }

    /// (cur 1-based, total)
    func findCounts() -> (Int, Int) {
        (findCur >= 0 ? findCur + 1 : 0, findMs.count)
    }

    /// 关闭：清命中 + 高亮。
    func findClear() {
        findRequestRevision &+= 1
        findRefreshWork?.cancel(); findRefreshWork = nil
        findActive = false
        findError = nil
        findNeedle = ""
        findMs = []; findCur = -1
        findHash &+= 1
        needsDisplay = true
    }

    /// 当前命中滚到视图垂直居中（对齐 linux find_scroll_cur）。
    private func findScrollCur() {
        guard findCur >= 0 else { return }
        let vrow = Int(findMs[findCur].abs - totalPushed)
        var off = rows() / 2 - vrow
        off = min(max(off, 0), sbCount)
        if off != scrollOff { scrollOff = off }
    }

    /// Match actual VT rows, independently of ANSI runs or character widths.
    private func findRowState(_ visRow: Int) -> Int {
        guard findActive && !findMs.isEmpty else { return 0 }
        let absRow = totalPushed + Int64(visRow - scrollOff)
        var lo = 0, hi = findMs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if findMs[mid].abs < absRow { lo = mid + 1 } else { hi = mid }
        }
        guard lo < findMs.count, findMs[lo].abs == absRow else { return 0 }
        return lo == findCur ? 2 : 1
    }

    private func findRowRect(_ visRow: Int) -> NSRect {
        NSRect(x: padX, y: geom.rowTop(visRow), width: max(0,bounds.width-padX*2), height: geom.cellH)
    }

    // ---- 行布局：按内容 hash 缓存 ----
    private func hashRow(_ line: [VCell]) -> Int {
        var hash = 1469598103934665603
        func mix(_ value: UInt32) { hash = (hash ^ Int(value)) &* 1099511628211 }
        func color(_ value: Theme.RGBA) -> UInt32 {
            (UInt32(value.r*255)<<24) | (UInt32(value.g*255)<<16) | (UInt32(value.b*255)<<8) | UInt32(value.a*255)
        }
        for cell in line {
            mix(cell.chars.0); mix(cell.chars.1); mix(cell.chars.2)
            mix(cell.chars.3); mix(cell.chars.4); mix(cell.chars.5)
            mix(UInt32(cell.width)); mix(UInt32(cell.attrs)); mix(color(cell.fg)); mix(color(cell.bg))
            mix(cell.hyperlink)
        }
        return hash
    }
    private func cellText(_ cell: VCell) -> String {
        if cell.chars.0 == 0 { return " " }
        var s = ""
        for cp in [cell.chars.0, cell.chars.1, cell.chars.2,
                   cell.chars.3, cell.chars.4, cell.chars.5] {
            if cp == 0 { break }
            s.unicodeScalars.append(UnicodeScalar(cp) ?? "\u{FFFD}")
        }
        return s
    }
    private func layoutRow(_ line: [VCell], visRow: Int, hash: Int) -> RowLayout {
        rowLayoutBuilds &+= 1
        var runs: [RowLayout.Run] = []
        var col = 0
        var runText = ""
        var runCells: [(text: String, column: Int, width: Int)] = []
        var runStart = 0
        var runKey: (UInt16, Theme.RGBA, Theme.RGBA) = (0, .init(0), .init(0))
        var inRun = false
        func flush() {
            guard inRun else { return }
            let x = geom.padX + CGFloat(runStart) * geom.cellW
            let wCells = col - runStart
            let bgc = runKey.2
            let hasBG = bgc != theme.bg
            let fg = runKey.1
            let a = runKey.0
            var f = font
            if a & UInt16(HB_ATTR_BOLD) != 0 { f = boldFont ?? font }
            if a & UInt16(HB_ATTR_ITALIC) != 0 { f = italicFont ?? f }
            var ul = 0
            if a & UInt16(HB_ATTR_DUNDERLINE) != 0 { ul = 2 }
            else if a & UInt16(HB_ATTR_UNDERLINE) != 0 { ul = 1 }
            else if a & UInt16(HB_ATTR_CURLY) != 0 { ul = 3 }
            let strike = a & UInt16(HB_ATTR_STRIKE) != 0
            let attr: [NSAttributedString.Key: Any] =
                [.font: f, .foregroundColor: fg.color, .kern: 0, .ligature: ligatures ? 2 : 0]
            let ns = NSAttributedString(string: runText, attributes: attr)
            var spans: [RowLayout.TextSpan] = []
            func appendSpan(_ text: String, column: Int, cells: Int, wideText: Bool = false) {
                let shaped = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attr))
                let advance = CGFloat(CTLineGetTypographicBounds(shaped, nil, nil, nil))
                let reserved = CGFloat(cells) * geom.cellW
                var scale = advance > reserved && advance > 0 ? reserved / advance : 1
                var scaleY: CGFloat = 1, baselineOffset: CGFloat = 0
                if wideText, advance > 0 {
                    let ink = CTLineGetBoundsWithOptions(shaped,.useGlyphPathBounds)
                    if !ink.isEmpty {
                        // Two cells reserve cursor/selection space, not a target
                        // font size. Keep native CJK glyphs at the selected size;
                        // only shrink uniformly if actual ink would overflow.
                        scale = min(1,reserved/advance,max(1,geom.cellH-2)/ink.height)
                        scaleY = scale
                        let baseline = min(max(geom.baseline,ink.maxY*scale+1),geom.cellH+ink.minY*scale-1)
                        baselineOffset = baseline-geom.baseline
                    }
                }
                spans.append(.init(text: text, column: column, cells: cells, line: shaped,
                    x: geom.padX + CGFloat(column) * geom.cellW + max(0, (reserved - advance * scale) / 2),
                    scaleX: scale, scaleY: scaleY, baselineOffset: baselineOffset))
            }
            // Keep the common fixed-pitch ASCII path batched. Shape fallback
            // graphemes separately and anchor the next span to its VT column;
            // CoreText's natural CJK/emoji advances cannot move later cells.
            var ascii = "", asciiStart = 0
            func flushASCII() {
                guard !ascii.isEmpty else { return }
                appendSpan(ascii, column: asciiStart, cells: ascii.utf8.count)
                ascii = ""
            }
            for cell in runCells {
                if f.isFixedPitch, cell.width == 1, cell.text.utf8.count == 1,
                   let byte = cell.text.utf8.first, (32...126).contains(byte) {
                    if ascii.isEmpty { asciiStart = cell.column }
                    ascii += cell.text
                } else {
                    flushASCII()
                    let wideText = cell.width == 2 && !cell.text.unicodeScalars.contains { $0.properties.isEmoji }
                    appendSpan(cell.text, column: cell.column, cells: cell.width, wideText:wideText)
                }
            }
            flushASCII()
            let bgRect = geom.cellRect(row: visRow, col: runStart,
                                       width: wCells)
            runs.append(RowLayout.Run(
                x: x, spans: spans,
                text: ns,
                underline: ul, strike: strike, color: fg,
                bgRect: bgRect, hasBG: hasBG,
                bgColor: bgc))
            runText = ""; runCells = []; inRun = false
        }
        while col < line.count {
            let cell = line[col]
            if cell.width == 0 { col += 1; continue }
            var s = cellText(cell)
            var fg = cell.fg, bgc = cell.bg
            if cell.attrs & UInt16(HB_ATTR_REVERSE) != 0 { swap(&fg, &bgc) }
            if cell.attrs & UInt16(HB_ATTR_DIM) != 0 {
                // Retain 55% of foreground contrast against this cell's
                // background. Multiplying RGB darkens light-theme text.
                fg = Theme.RGBA(r: bgc.r+(fg.r-bgc.r)*0.55,
                                g: bgc.g+(fg.g-bgc.g)*0.55,
                                b: bgc.b+(fg.b-bgc.b)*0.55)
            }
            if cell.attrs & UInt16(HB_ATTR_CONCEAL) != 0 { s = " " }
            let w = cell.width == 2 ? 2 : 1
            let key = (cell.hyperlink == 0 ? cell.attrs : cell.attrs | UInt16(HB_ATTR_UNDERLINE), fg, bgc)
            if inRun && (key != runKey) { flush() }
            if !inRun { runStart = col; runKey = key; inRun = true }
            runText += s
            runCells.append((s, col, w))
            col += w
        }
        flush()
        return RowLayout(runs: runs, hash: hash)
    }
    func selectionRegions() -> [TerminalSelectionRegion] {
        guard hasSel else { return [] }
        snapshot()
        var rectangles: [CGRect] = []
        var contentEnd = 0
        for row in 0..<min(grid.count,min(gridRows,rows())) {
            let cells = grid[row].enumerated().filter {
                $0.element.width > 0 && inSelection(srow:row-scrollOff,col:$0.offset)
            }
            guard let first = cells.first,let last = cells.last else { continue }
            let end: Int
            if blockSel { end = last.offset+Int(last.element.width) }
            else {
                let meaningful = cells.last { $0.element.chars.0 != 0 && $0.element.chars.0 != 32 }
                end = meaningful.map { $0.offset+Int($0.element.width) } ?? first.offset
            }
            // Keep blank markers only between selected runs of text.
            if end > first.offset { contentEnd = rectangles.count + 1 }
            else if rectangles.isEmpty { continue }
            let width = end > first.offset ? CGFloat(end-first.offset)*geom.cellW : min(3,geom.cellW)
            rectangles.append(CGRect(x:geom.padX+CGFloat(first.offset)*geom.cellW,
                y:geom.rowTop(row),width:width,height:geom.cellH))
        }
        rectangles.removeLast(rectangles.count - contentEnd)
        return TerminalSelectionRegion.joined(rectangles)
    }
    private func drawSelection(ctx: CGContext) {
        let regions = selectionRegions()
        guard !regions.isEmpty else { return }
        ctx.saveGState();ctx.setShouldAntialias(true);ctx.beginPath()
        theme.selection.color.setFill()
        // Fill the combined bands once so translucent shared edges do not
        // accumulate alpha or leave hairline seams at fractional row heights.
        for region in regions { ctx.addPath(region.path) }
        ctx.fillPath();ctx.restoreGState()
    }

    // ---- 绘制（无 vt 锁）----
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        terminalBackground.color.setFill(); ctx.fill(bounds)
        snapshot()
        let visRows = min(gridRows, rows())
        var layouts: [RowLayout] = []
        for vis in 0..<visRows where vis < grid.count {
            let line = grid[vis]
            let h = rowHashes[vis] ^ findHash
            var lay = rowLayouts[vis]
            if lay == nil || lay!.hash != h {
                lay = layoutRow(line, visRow: vis, hash: h)
                rowLayouts[vis] = lay
            }
            layouts.append(lay!)
            drawRowBackground(ctx:ctx,lay:lay!,visRow:vis)
        }
        drawSelection(ctx:ctx)
        for (row,layout) in layouts.enumerated() { drawRowText(ctx:ctx,lay:layout,visRow:row) }
        if rowLayouts.count > visRows * 2 {
            for k in rowLayouts.keys where k >= visRows { rowLayouts[k] = nil }
        }
        if case let .text(line,origin,_,clip,_) = completionPaint() {
            ctx.saveGState();ctx.clip(to:clip);ctx.textMatrix = .identity
            ctx.translateBy(x:origin.x,y:origin.y);ctx.scaleBy(x:1,y:-1)
            ctx.textPosition = .zero;CTLineDraw(line,ctx);ctx.restoreGState()
        }
        drawCursor(ctx: ctx)
        drawMarked(ctx: ctx)
        drawScroller(ctx: ctx)
        if bellTimer != nil {
            ctx.saveGState()
            theme.fg.color.withAlphaComponent(0.35).setStroke()
            ctx.setLineWidth(2)
            ctx.stroke(bounds.insetBy(dx: 1, dy: 1))
            ctx.restoreGState()
        }
    }

    private func metalPaints() -> [TerminalPaint] {
        snapshot()
        var paints: [TerminalPaint] = []
        let visible = min(grid.count, min(gridRows, rows()))
        var layouts: [RowLayout] = []
        for row in 0..<visible {
            let hash = rowHashes[row] ^ findHash
            let layout: RowLayout
            if let cached = rowLayouts[row], cached.hash == hash { layout = cached }
            else { layout = layoutRow(grid[row], visRow: row, hash: hash); rowLayouts[row] = layout }
            layouts.append(layout)
            for run in layout.runs where run.hasBG { paints.append(.rect(run.bgRect, run.bgColor)) }
            let state = findRowState(row)
            if state != 0 {
                let rect = findRowRect(row), tint = state == 2 ? TerminalFindStyle.current : TerminalFindStyle.all
                paints.append(.rect(rect, TerminalFindStyle.composite(tint,over:theme.bg), radius:3))
                for run in layout.runs where run.hasBG {
                    let background = TerminalFindStyle.composite(run.bgColor,over:theme.bg)
                    paints.append(.rect(run.bgRect.intersection(rect), TerminalFindStyle.composite(tint,over:background), clip:rect))
                }
                if state == 2 {
                    paints.append(.rect(rect.insetBy(dx:-1,dy:-1), TerminalFindStyle.composite(TerminalFindStyle.outline,over:theme.bg), radius:4, stroke:1))
                }
            }
        }
        for region in selectionRegions() { paints.append(.selection(region.rect,theme.selection,corners:region.corners)) }
        for (row,layout) in layouts.enumerated() {
            for run in layout.runs {
                for span in run.spans {
                    paints.append(.text(span.line, CGPoint(x:span.x,y:geom.baselineY(row:row)+span.baselineOffset),
                        CGPoint(x:span.scaleX,y:span.scaleY),geom.cellRect(row:row,col:span.column,width:span.cells),run.color))
                }
                let r = run.bgRect
                if run.underline == 1 || run.underline == 2 {
                    let width: CGFloat = run.underline == 2 ? 2 : 1
                    paints.append(.rect(CGRect(x:r.minX-width/2,y:r.maxY-2-width/2,width:r.width+width,height:1+width),run.color,stroke:width))
                } else if run.underline == 3 {
                    var point = CGPoint(x:r.minX,y:r.maxY-2), up = false
                    while point.x < r.maxX {
                        up.toggle(); let next = CGPoint(x:point.x+2,y:r.maxY-(up ? 3 : 2))
                        paints.append(.line(point,next,1,run.color)); point = next
                    }
                }
                if run.strike { paints.append(.rect(CGRect(x:r.minX-0.5,y:r.midY-0.5,width:r.width+1,height:2),run.color,stroke:1)) }
            }
        }
        if rowLayouts.count > visible * 2 { for key in rowLayouts.keys where key >= visible { rowLayouts[key] = nil } }
        if curVis, scrollOff == 0, curRow >= 0, Int(curRow) < visible {
            let row = Int(curRow), line = grid[Int(curRow)]
            var col = max(0,Int(curCol))
            if col < line.count, line[col].width == 0, col > 0 { col -= 1 }
            let width = col < line.count && line[col].width == 2 ? 2 : 1
            let rect = geom.cellRect(row:row,col:col,width:width)
            let style = curShape == 0 ? Int32(cursorStyle) : curShape
            let on = !isPreview || cursorOn
            if style == 2 {
                if on { paints.append(.rect(CGRect(x:rect.minX,y:rect.maxY-2,width:rect.width,height:2),theme.cursor)) }
            } else if style == 3 {
                if on { paints.append(.rect(CGRect(x:rect.minX,y:rect.minY,width:2,height:rect.height),theme.cursor)) }
            } else if on {
                var cursor = theme.cursor; cursor.a = 0.85
                paints.append(.rect(rect,cursor))
                if col < line.count, line[col].chars.0 != 0 {
                    let shaped = CTLineCreateWithAttributedString(NSAttributedString(string:cellText(line[col]),attributes:[.font:font,.foregroundColor:theme.bg.color]))
                    paints.append(.text(shaped,CGPoint(x:rect.minX,y:geom.baselineY(row:row)),CGPoint(x:1,y:1),bounds,theme.bg))
                }
            } else { paints.append(.rect(rect,theme.cursor,stroke:1)) }
        }
        if markedRng.location != NSNotFound, markedText.length > 0, scrollOff == 0 {
            let text = NSMutableAttributedString(attributedString:markedText)
            text.addAttributes([.font:font,.foregroundColor:theme.fg.color],range:NSRange(0..<text.length))
            let x = geom.padX+CGFloat(curCol)*geom.cellW, y = geom.rowTop(Int(curRow)), width = text.size().width
            var background = theme.selection; background.a = 0.5
            paints.append(.rect(CGRect(x:x,y:y,width:width,height:geom.cellH),background))
            paints.append(.text(CTLineCreateWithAttributedString(text),CGPoint(x:x,y:geom.baselineY(row:Int(curRow))),CGPoint(x:1,y:1),bounds,theme.fg))
            paints.append(.line(CGPoint(x:x,y:geom.baselineY(row:Int(curRow))+1),CGPoint(x:x+width,y:geom.baselineY(row:Int(curRow))+1),1,theme.fg))
        }
        if let thumb = Self.scrollThumbRect(in:bounds,padding:padY,visibleRows:visible,scrollback:sbCount,offset:scrollOff) {
            paints.append(.rect(thumb.insetBy(dx:2,dy:2),theme.border,radius:3))
        }
        if bellTimer != nil { var color = theme.fg; color.a = 0.35; paints.append(.rect(bounds,color,stroke:2)) }
        if let ghost=completionPaint() { paints.append(ghost) }
        return paints
    }

    private func drawRowBackground(ctx: CGContext, lay: RowLayout, visRow: Int) {
        // Paint real SGR backgrounds, then the row highlight, then untouched
        // ANSI glyph colors. Searching must not rewrite the terminal output.
        ctx.saveGState(); ctx.setShouldAntialias(false)
        for run in lay.runs where run.hasBG {
            run.bgColor.color.setFill()
            ctx.fill(run.bgRect)
        }
        ctx.restoreGState()
        let state = findRowState(visRow)
        if state != 0 {
            let rect = findRowRect(visRow)
            let overlay = state == 2 ? TerminalFindStyle.current : TerminalFindStyle.all
            let path = CGPath(roundedRect:rect,cornerWidth:3,cornerHeight:3,transform:nil)
            TerminalFindStyle.composite(overlay,over:theme.bg).color.setFill()
            ctx.addPath(path); ctx.fillPath()
            // Keep explicit SGR/selection backgrounds under the same row tint.
            // Opaque sRGB results avoid monitor-dependent alpha blending.
            ctx.saveGState(); ctx.addPath(path); ctx.clip()
            ctx.setShouldAntialias(false)
            for run in lay.runs where run.hasBG {
                let background = TerminalFindStyle.composite(run.bgColor,over:theme.bg)
                TerminalFindStyle.composite(overlay,over:background).color.setFill()
                ctx.fill(run.bgRect)
            }
            ctx.restoreGState()
            if state == 2 {
                TerminalFindStyle.composite(TerminalFindStyle.outline,over:theme.bg).color.setStroke(); ctx.setLineWidth(1)
                ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
                ctx.strokePath()
            }
        }
    }
    private func drawRowText(ctx: CGContext, lay: RowLayout, visRow: Int) {
        for run in lay.runs {
            for span in run.spans {
                ctx.saveGState()
                ctx.clip(to: geom.cellRect(row: visRow, col: span.column, width: span.cells))
                ctx.translateBy(x: span.x, y: geom.baselineY(row: visRow)+span.baselineOffset)
                ctx.scaleBy(x: span.scaleX, y: -span.scaleY)
                ctx.textMatrix = .identity
                ctx.textPosition = .zero
                CTLineDraw(span.line, ctx)
                ctx.restoreGState()
            }
            if run.underline > 0 || run.strike {
                run.color.color.setStroke()
                let r = run.bgRect
                if run.underline == 1 || run.underline == 2 {
                    ctx.setLineWidth(run.underline == 2 ? 2 : 1)
                    ctx.stroke(CGRect(x: r.minX, y: r.maxY - 2,
                                      width: r.width, height: 1))
                } else if run.underline == 3 {
                    ctx.setLineWidth(1)
                    var x = r.minX; var up = false
                    ctx.move(to: CGPoint(x: x, y: r.maxY - 2))
                    while x < r.maxX {
                        x += 2; up.toggle()
                        ctx.addLine(to: CGPoint(x: x,
                                                y: r.maxY - (up ? 3 : 2)))
                    }
                    ctx.strokePath()
                }
                if run.strike {
                    ctx.setLineWidth(1)
                    ctx.stroke(CGRect(x: r.minX, y: r.midY,
                                      width: r.width, height: 1))
                }
            }
        }
    }

    private func drawCursor(ctx: CGContext) {
        guard curVis, scrollOff == 0, curRow >= 0, curRow < gridRows else { return }
        // 光标所在格：宽字符头占 2 列；落在尾格时回到头格。
        var col = Int(curCol)
        var w = 1
        if Int(curRow) < grid.count {
            let line = grid[Int(curRow)]
            if col < line.count, line[col].width == 0, col > 0 { col -= 1 }
            if col < line.count, line[col].width == 2 { w = 2 }
        }
        let r = geom.cellRect(row: Int(curRow), col: col, width: w)
        let style = curShape == 0 ? Int32(cursorStyle) : curShape
        switch style {
        case 2:
            guard !isPreview || cursorOn else { return }
            theme.cursor.color.setFill()
            ctx.fill(CGRect(x: r.minX, y: r.maxY - 2,
                            width: r.width, height: 2))
        case 3:
            guard !isPreview || cursorOn else { return }
            theme.cursor.color.setFill()
            ctx.fill(CGRect(x: r.minX, y: r.minY, width: 2, height: r.height))
        default:
            if !isPreview || cursorOn {
                theme.cursor.color.withAlphaComponent(0.85).setFill()
                ctx.fill(r)
                // 反色重绘光标下的字符（含宽字符两列）
                if Int(curRow) < grid.count, col < grid[Int(curRow)].count {
                    let c = grid[Int(curRow)][col]
                    let txt = cellText(c)
                    if c.chars.0 != 0 {
                        let ns = NSAttributedString(
                            string: txt,
                            attributes: [.font: font,
                                         .foregroundColor: theme.bg.color])
                        let line = CTLineCreateWithAttributedString(ns)
                        ctx.saveGState()
                        ctx.translateBy(x: r.minX,
                                        y: geom.baselineY(row: Int(curRow)))
                        ctx.scaleBy(x: 1, y: -1)
                        ctx.textMatrix = .identity
                        ctx.textPosition = .zero
                        CTLineDraw(line, ctx)
                        ctx.restoreGState()
                    }
                }
            } else {
                theme.cursor.color.setStroke()
                ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
            }
        }
    }

    private func drawMarked(ctx: CGContext) {
        guard markedRng.location != NSNotFound, markedText.length > 0,
              scrollOff == 0 else { return }
        let str = NSMutableAttributedString(attributedString: markedText)
        str.addAttributes([.font: font,
                           .foregroundColor: theme.fg.color,
                           .underlineStyle: NSUnderlineStyle.single.rawValue],
                          range: NSRange(0..<str.length))
        let x = geom.padX + CGFloat(curCol)*geom.cellW
        let y = geom.rowTop(Int(curRow))
        let w = str.size().width
        theme.selection.color.withAlphaComponent(0.5).setFill()
        ctx.fill(CGRect(x: x, y: y, width: w, height: geom.cellH))
        let line = CTLineCreateWithAttributedString(str)
        ctx.saveGState()
        ctx.translateBy(x: x, y: geom.baselineY(row: Int(curRow)))
        ctx.scaleBy(x: 1, y: -1)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawScroller(ctx: CGContext) {
        guard let thumb = Self.scrollThumbRect(in: bounds, padding: padY,
            visibleRows: min(gridRows, rows()), scrollback: sbCount, offset: scrollOff) else { return }
        // Final CSS: 9pt border box, r5, with a 2pt transparent border.
        // Its painted content is 5pt wide and uses the active theme border.
        theme.border.color.setFill()
        ctx.addPath(CGPath(roundedRect: thumb.insetBy(dx: 2, dy: 2), cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()
    }

    static func scrollThumbRect(in bounds: NSRect, padding: CGFloat,
                                visibleRows: Int, scrollback: Int, offset: Int) -> NSRect? {
        let track = max(0, bounds.height-padding*2)
        guard scrollback > 0, visibleRows > 0, track > 0, bounds.width >= 9 else { return nil }
        let height = min(track, max(9, track*CGFloat(visibleRows)/CGFloat(scrollback+visibleRows)))
        let fraction = CGFloat(min(scrollback,max(0,offset)))/CGFloat(scrollback)
        return NSRect(x: bounds.maxX-9, y: padding+(track-height)*(1-fraction), width: 9, height: height)
    }

    // ---- 选择 ----
    private func inSelection(srow: Int, col: Int) -> Bool {
        guard hasSel, let a = selAnchor, let c = selCaret else { return false }
        if blockSel {
            let r0 = min(a.row, c.row), r1 = max(a.row, c.row)
            let c0 = min(a.col, c.col), c1 = max(a.col, c.col)
            return srow >= r0 && srow <= r1 && col >= c0 && col < c1
        }
        let (p0, p1) = (a.row, a.col) <= (c.row, c.col) ? (a, c) : (c, a)
        if srow < p0.row || srow > p1.row { return false }
        if srow == p0.row && srow == p1.row {
            return col >= p0.col && col < p1.col
        }
        if srow == p0.row { return col >= p0.col }
        if srow == p1.row { return col < p1.col }
        return true
    }
    func selectionDidChange() {
        if window != nil { NSAccessibility.post(element: self, notification: .selectedTextChanged) }
    }

    func copySelection(write: (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0,forType:.string)
    }) {
        guard hasSel, let a = selAnchor, let c = selCaret,
              let vt = self.vt else { return }
        hb_vt_lock(vt); defer { hb_vt_unlock(vt) }
        let p0 = (a.row, a.col) <= (c.row, c.col) ? a : c
        let p1 = (a.row, a.col) <= (c.row, c.col) ? c : a
        let c0 = blockSel ? min(a.col, c.col) : p0.col
        let c1 = blockSel ? max(a.col, c.col) : p1.col
        guard let s = hb_vt_get_text(vt, Int32(p0.row), Int32(c0),
                                     Int32(p1.row), Int32(c1),
                                     blockSel) else { return }
        defer { free(s) }
        write(String(cString:s))
    }

    private func cellAt(_ p: NSPoint) -> SelPt {
        let (r, c) = geom.cellAt(p)
        return SelPt(row: r - scrollOff, col: c)
    }

    private enum HistoryDrag {
        case thumb(CGFloat), track, selection
    }
    private var historyDrag: HistoryDrag?
    private var edgeTimer: Timer?
    private var dragPoint = NSPoint.zero

    private func endHistoryDrag() {
        historyDrag = nil
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    private func historyThumb() -> NSRect? {
        guard let vt, !hb_vt_altscreen(vt) else { return nil }
        sbCount = Int(hb_vt_scrollback_count(vt))
        return Self.scrollThumbRect(in:bounds, padding:padY, visibleRows:rows(),
                                    scrollback:sbCount, offset:scrollOff)
    }

    private func moveHistory(to offset:Int) {
        scrollPixels = 0
        scrollOff = min(sbCount,max(0,offset))
        invalidateLayout()
        poke()
    }

    private func updateEdgeScroll() {
        let distance = dragPoint.y < padY ? padY - dragPoint.y :
            min(0,geom.rowTop(rows()) - dragPoint.y)
        let step = distance >= 0 ? 1 : -1
        guard distance != 0, let vt, !hb_vt_altscreen(vt), selAnchor != nil,
              step > 0 ? scrollOff < Int(hb_vt_scrollback_count(vt)) : scrollOff > 0 else {
            edgeTimer?.invalidate()
            edgeTimer = nil
            return
        }
        if edgeTimer == nil {
            let timer = Timer(timeInterval:0.05,repeats:true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.updateEdgeScroll()
            }
            edgeTimer = timer
            RunLoop.main.add(timer,forMode:.common)
        }
        sbCount = Int(hb_vt_scrollback_count(vt))
        moveHistory(to:scrollOff + step * min(12,1 + Int(abs(distance)/geom.cellH)))
        extendSelection()
    }

    override func mouseDown(with e: NSEvent) {
        endHistoryDrag()
        toolTip = nil
        onFocusRequest?()
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        linkPress=nil;linkGesture=false
        if p.x >= bounds.maxX-9, let thumb = historyThumb(),
           p.y >= padY, p.y <= bounds.maxY-padY {
            if thumb.contains(p) {
                historyDrag = .thumb(p.y-thumb.minY)
            } else {
                historyDrag = .track
                moveHistory(to:scrollOff + (p.y < thumb.minY ? rows() : -rows()))
            }
            return
        }
        if e.modifierFlags.contains(.command),let window,e.window === window,
           let vt,let url=hyperlink(at:p) {
            linkGesture=true;linkPress=LinkPress(vt:vt,url:url,window:window)
            return
        }
        if reportsMouse(e) {
            reportMouseButton(e,button:1,pressed:true)
            return
        }
        historyDrag = .selection
        blockSel = e.modifierFlags.contains(.option)
        selectionUnit = .character; selectionOrigin = nil; wordSelectionCache = nil
        let c = cellAt(p)
        if e.clickCount == 2, let word = wordSelection(at:c) {
            selAnchor = word.start;selCaret = word.end
            if !blockSel { selectionUnit = .word;selectionOrigin = word }
        } else if e.clickCount >= 3 {
            selAnchor = SelPt(row: c.row, col: 0)
            selCaret = SelPt(row: c.row, col: cols())
            if !blockSel, let start = selAnchor, let end = selCaret {
                selectionUnit = .line;selectionOrigin = (start,end)
            }
        } else if e.modifierFlags.contains(.shift), selAnchor != nil {
            selCaret = c
        } else {
            selAnchor = c; selCaret = c
        }
        selectionDidChange(); poke()
    }
    private func wordSelection(at point: SelPt) -> (start:SelPt,end:SelPt)? {
        guard let vt else { return nil }
        hb_vt_lock(vt);defer { hb_vt_unlock(vt) }
        var rowCount:Int32 = 0,columnCount:Int32 = 0;hb_vt_size(vt,&rowCount,&columnCount)
        let row = min(Int(rowCount)-1,max(-Int(hb_vt_scrollback_count(vt)),point.row))
        let column = min(Int(columnCount)-1,max(0,point.col)),generation = hb_vt_generation(vt)
        if wordSelectionCache?.vt != vt || wordSelectionCache?.generation != generation || wordSelectionCache?.row != row {
            var cells: [TerminalWordSelection.Cell] = []
            for col in 0..<Int(columnCount) {
                var cell = hb_cell()
                guard hb_vt_get_cell(vt,Int32(row),Int32(col),&cell),cell.width > 0 else { continue }
                let text = [cell.chars.0,cell.chars.1,cell.chars.2,cell.chars.3,cell.chars.4,cell.chars.5]
                    .filter { $0 != 0 }.compactMap(UnicodeScalar.init).map(String.init).joined()
                cells.append(.init(column:col,width:Int(cell.width),text:text.isEmpty ? " " : text))
            }
            wordSelectionCache = (vt,generation,row,TerminalWordSelection(cells:cells))
        }
        guard let range = wordSelectionCache?.words.columns(at:column) else { return nil }
        return (.init(row:row,col:range.lowerBound),.init(row:row,col:range.upperBound))
    }
    override func mouseDragged(with e: NSEvent) {
        if linkGesture { linkPress=nil;return }
        if mouseVT == vt,mouseButtons.contains(1) {
            reportMouseDrag(e)
            return
        }
        dragPoint = convert(e.locationInWindow,from:nil)
        switch historyDrag {
        case .thumb(let grab):
            guard let thumb = historyThumb() else { return }
            let travel = bounds.height - 2*padY - thumb.height
            guard travel > 0 else { return }
            let fraction = min(1,max(0,(dragPoint.y-grab-padY)/travel))
            moveHistory(to:Int(((1-fraction)*CGFloat(sbCount)).rounded()))
        case .selection:
            extendSelection()
            if edgeTimer == nil { updateEdgeScroll() }
        case .track, nil: return
        }
    }
    private func extendSelection() {
        let (row,col) = geom.cellAt(dragPoint)
        let point = SelPt(row:min(rows()-1,max(0,row))-scrollOff,col:min(cols(),max(0,col)))
        if let origin = selectionOrigin, selectionUnit != .character {
            let target: (start:SelPt,end:SelPt)? = selectionUnit == .word ? wordSelection(at:point)
                : (.init(row:point.row,col:0),.init(row:point.row,col:cols()))
            if let target {
                if (target.start.row,target.start.col) < (origin.start.row,origin.start.col) {
                    selAnchor = origin.end;selCaret = target.start
                } else {
                    selAnchor = origin.start
                    selCaret = (target.end.row,target.end.col) > (origin.end.row,origin.end.col) ? target.end : origin.end
                }
            }
        } else { selCaret = point }
        if selAnchor == nil { selAnchor = selCaret }
        selectionDidChange(); poke()
    }
    override func mouseUp(with e: NSEvent) {
        let drag = historyDrag
        endHistoryDrag()
        if case .thumb = drag { return }
        if case .track = drag { return }
        if linkGesture {
            linkGesture=false
            let press=linkPress;linkPress=nil
            guard let press,let window,press.window === window,e.window === window,
                  e.modifierFlags.contains(.command),vt == press.vt,
                  hyperlink(at:convert(e.locationInWindow,from:nil)) == press.url else { return }
            if let onMarkdownPath {
                if press.url.scheme == "harbor-markdown",let path = URLComponents(url:press.url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{ $0.name == "path" })?.value { onMarkdownPath(path); return }
                if press.url.isFileURL,MarkdownDocument.isMarkdownPath(press.url.path) { onMarkdownPath(press.url.path); return }
            }
            if !openLink(press.url) { OperationFeedback.info(L("无法打开链接"),in:self,kind:.err) }
            return
        }
        reportMouseButton(e,button:1,pressed:false)
        selectionUnit = .character;selectionOrigin = nil;wordSelectionCache = nil
        if !hasSel { selAnchor = nil; selCaret = nil }
        selectionDidChange(); poke()
    }
    override func rightMouseDown(with e: NSEvent) {
        reportMouseButton(e,button:3,pressed:true)
    }
    override func rightMouseUp(with e: NSEvent) {
        reportMouseButton(e,button:3,pressed:false)
    }
    override func rightMouseDragged(with e: NSEvent) { reportMouseDrag(e) }
    override func otherMouseDragged(with e: NSEvent) { reportMouseDrag(e) }
    override func otherMouseDown(with e: NSEvent) {
        reportMouseButton(e,button:2,pressed:true)
    }
    override func otherMouseUp(with e: NSEvent) {
        reportMouseButton(e,button:2,pressed:false)
    }
    private func reportsMouse(_ event: NSEvent) -> Bool {
        guard canWriteInput, let vt else { return false }
        return hb_vt_mouse_mode(vt) != 0 && !event.modifierFlags.contains(.shift)
    }
    private func reportMouseDrag(_ event: NSEvent) {
        guard mouseVT == vt,!mouseButtons.isEmpty, let vt,hb_vt_mouse_mode(vt) >= 2 else { return }
        sendMouse(convert(event.locationInWindow, from:nil), button:0, pressed:false, mods:event.modifierFlags)
    }
    private func reportMouseButton(_ event:NSEvent,button:Int32,pressed:Bool) {
        if pressed {
            guard reportsMouse(event) else { return }
            if mouseVT != vt { mouseButtons.removeAll(); mouseVT = vt }
            mouseButtons.insert(button)
        } else {
            let original = mouseVT
            guard mouseButtons.remove(button) != nil else { return }
            if mouseButtons.isEmpty { mouseVT = nil }
            guard original == vt else { return }
        }
        sendMouse(convert(event.locationInWindow,from:nil),button:button,pressed:pressed,mods:event.modifierFlags)
    }

    private func sendMouse(_ p: NSPoint, button: Int32, pressed: Bool,
                           mods: NSEvent.ModifierFlags) {
        guard canWriteInput, let vt = self.vt else { return }
        guard hb_vt_mouse_mode(vt) != 0 else { return }
        var remoteRows:Int32 = 0, remoteCols:Int32 = 0
        hb_vt_size(vt,&remoteRows,&remoteCols)
        guard remoteRows > 0,remoteCols > 0 else { return }
        var (row, col) = geom.cellAt(p)
        row = min(max(row, 0), Int(remoteRows) - 1)
        col = min(max(col, 0), Int(remoteCols) - 1)
        hb_vt_mouse(vt, Int32(row), Int32(col), button, pressed,
                    KeyMap.mods(mods.rawValue, optionIsMeta: true))
    }

    override func scrollWheel(with e: NSEvent) {
        toolTip = nil
        if let viewport = enclosingScrollView as? ShareTerminalViewport, viewport.isClipped {
            viewport.scrollWheel(with:e); return
        }
        guard let vt = self.vt else { return }
        // Use AppKit's line delta for a mouse wheel and pixel delta for a
        // trackpad. Both already include the system/device direction setting;
        // applying isDirectionInvertedFromDevice again would reverse it twice.
        let delta = e.hasPreciseScrollingDeltas
            ? e.scrollingDeltaY : e.deltaY * geom.cellH
        guard delta.isFinite, delta != 0 else { return }
        if hb_vt_altscreen(vt) && canWriteInput {
            scrollPixels = 0
            if hb_vt_mouse_mode(vt) != 0 {
                let (row, col) = geom.cellAt(
                    convert(e.locationInWindow, from: nil))
                let btn: Int32 = delta > 0 ? 4 : 5
                for _ in 0..<max(1, Int(abs(delta)/geom.cellH)) {
                    hb_vt_mouse(vt, Int32(row), Int32(col), btn, true, 0)
                }
            } else {
                for _ in 0..<max(1, Int(abs(delta)/geom.cellH)) {
                    hb_vt_key(vt, delta > 0 ? hb_key(rawValue: 5)
                                            : hb_key(rawValue: 6), 0)
                }
            }
            return
        }
        // AppKit's positive delta reveals earlier content. History offsets
        // grow upwards, unlike the document coordinates of an NSScrollView.
        sbCount = Int(hb_vt_scrollback_count(vt))
        scrollOff = min(scrollOff, sbCount)
        scrollPixels += delta
        let off = Int(scrollPixels / geom.cellH)
        scrollPixels -= CGFloat(off) * geom.cellH
        scrollOff = min(max(scrollOff + off, 0), sbCount)
        if (scrollOff == 0 && scrollPixels < 0) ||
           (scrollOff == sbCount && scrollPixels > 0) { scrollPixels = 0 }
        invalidateLayout(); poke()
    }

    // ---- 键盘 ----
    override func keyDown(with e: NSEvent) {
        guard acceptsInput else { handleKey(e); return }
        // Text services turn Return/Tab/arrows into editor commands and may
        // consume them without inserting text. Outside an IME composition,
        // these are terminal keys and must retain their physical modifiers.
        // Cocoa also maps Control-letter shortcuts to editor commands (such
        // as cancelOperation/moveToBeginningOfLine). Send terminal controls
        // before text services can consume them or strip their modifiers.
        let terminalControl = e.modifierFlags.contains(.control)
            && !e.modifierFlags.contains(.command)
        if !hasMarkedText(), KeyMap.specialKey(e.keyCode) != nil || terminalControl {
            handleKey(e)
            return
        }
        if inputContext?.handleEvent(e) == true { return }
        handleKey(e)
    }
    func handleKey(_ e: NSEvent) {
        if e.keyCode == 53,
           e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           (window as? MainWindow)?.dismissTopOverlay() == true { return }
        // Esc 先关 find bar（不发给 session，对齐 linux Esc-first）
        if findActive && e.keyCode == 53 {
            onFindClose?()
            return
        }
        guard acceptsInput else { return }
        if !hasMarkedText(),e.modifierFlags.intersection([.shift,.command,.option,.control]).isEmpty,
           let suffix=completionSuffix {
            if e.keyCode == 48 || e.keyCode == 124 {
                insertText(suffix,replacementRange:NSRange(location:NSNotFound,length:0));poke();return
            }
            if e.keyCode == 53 { completion.dismiss();poke();return }
        }
        let mods = KeyMap.mods(e.modifierFlags.rawValue,
                               optionIsMeta: optionIsMeta)
        if let k = KeyMap.specialKey(e.keyCode) {
            mirrorInput(.key(k, mods))
            sendSpecial(k, mods)
            return
        }
        if mods & KeyMap.HB_MOD_CTRL != 0,
           let ch = e.charactersIgnoringModifiers?.lowercased().first,
           ch >= "a" && ch <= "z" {
            mirrorInput(.raw(Data([ch.asciiValue! - 96])))
            sendCtrlByte(ch.asciiValue!)
            return
        }
        guard let str = e.characters, let uni = str.unicodeScalars.first
        else { return }
        var m2 = mods
        if optionIsMeta && e.modifierFlags.contains(.option) {
            m2 |= KeyMap.HB_MOD_ALT
        }
        mirrorInput(.unichar(uni.value, m2))
        sendUnichar(uni.value, m2)
    }

    /// Reveal the edit line immediately, including IME, paste and offline input.
    private func revealInputLine() {
        guard canWriteInput || offlineInput != nil else { return }
        guard scrollOff != 0 || scrollPixels != 0 else { return }
        scrollOff = 0; scrollPixels = 0
        selAnchor = nil; selCaret = nil; selectionDidChange()
        invalidateLayout(); poke(); needsDisplay = true
    }
    /// External writable input uses the VT output callback; read-only peers
    /// keep their history position and receive printable-input feedback.
    private func sendSpecial(_ k: Int32, _ mods: Int32) {
        if autocompleteEnabled {
            if k == KeyMap.HB_KEY_ENTER { completion.reset() }
            else if k == KeyMap.HB_KEY_BACKSPACE && mods == 0 { completion.backspace() }
            else { completion.invalidate() }
        }
        poke()
        revealInputLine()
        if let offlineInput { offlineInput(.key(k, mods)); return }
        if let v = extVt {
            if extWritable {
                hb_vt_key(v, hb_key(rawValue: UInt32(k)), mods)
            }
            return
        }
        guard let s = session, s.alive else { return }
        if k == Int32(HB_KEY_ENTER.rawValue),mods == 0,let prefix = hb_session_input_prefix(s.sess) {
            onCommandSubmit?(String(cString:prefix)); free(prefix)
        }
        hb_session_key(s.sess, hb_key(rawValue: UInt32(k)), mods)
    }
    private func sendCtrlByte(_ letter: UInt8) {
        if autocompleteEnabled {
            if letter == 117 || letter == 99 { completion.reset() } else { completion.invalidate() }
        }
        poke()
        revealInputLine()
        if let offlineInput { offlineInput(.raw(Data([letter - 96]))); return }
        if let v = extVt {
            // vterm 的 ctrl+字母编码即控制字节（对齐 hb_vt_unichar mods）
            if extWritable {
                hb_vt_unichar(v, UInt32(letter), KeyMap.HB_MOD_CTRL)
            }
            return
        }
        guard let s = session, s.alive else { return }
        var b = letter - 96
        withUnsafeBytes(of: &b) {
            hb_session_write(s.sess, $0.baseAddress!
                .assumingMemoryBound(to: CChar.self), 1)
        }
    }
    private func sendUnichar(_ u: UInt32, _ mods: Int32) {
        if autocompleteEnabled {
            if mods == 0,let scalar=UnicodeScalar(u) { completion.insert(String(scalar)) }
            else { completion.invalidate() }
        }
        poke()
        revealInputLine()
        if let offlineInput { offlineInput(.unichar(u, mods)); return }
        if let v = extVt {
            if extWritable {
                hb_vt_unichar(v, u, mods)
            } else {
                onDeadInput?(UnicodeScalar(u).map { String($0) } ?? "")
            }
            return
        }
        guard let s = session, s.alive else { return }
        hb_session_unichar(s.sess, u, mods)
    }
    private func sendPasteText(_ str: String) {
        if autocompleteEnabled { completion.insert(str) };poke()
        if !str.isEmpty { revealInputLine() }
        if let offlineInput { offlineInput(.paste(str)); return }
        if let v = extVt {
            if extWritable {
                str.withCString { hb_vt_paste(v, $0) }
            } else {
                onDeadInput?(str)
            }
            return
        }
        guard let s = session, s.alive else { return }
        str.withCString { hb_session_paste(s.sess, $0) }
    }

    func paste() {
        guard acceptsInput,
              let str = NSPasteboard.general.string(forType: .string) else { return }
        mirrorInput(.paste(str))
        sendPasteText(str)
    }

    func handleFileDrag(_ sender:NSDraggingInfo, perform:Bool, option:Bool = NSEvent.modifierFlags.contains(.option)) -> Bool {
        guard !isPreview, offlineInput == nil, extVt == nil, let session, session.alive,
              sender.draggingSourceOperationMask.contains(.copy),
              let urls = TerminalFileDrop.urls(from:sender.draggingPasteboard) else { return false }
        if let callback = perform ? onFilesDrop : onFilesHover {
            return callback(urls,convert(sender.draggingLocation,from:nil),option)
        }
        guard session.isLocal, let text = TerminalFileDrop.text(paths:urls.map { option ? $0.lastPathComponent : $0.path }) else { return false }
        if !perform {
            let preview = localDropPreview ?? FileDropPreview(identifier:"local-file-drop-overlay")
            localDropPreview = preview
            preview.show(in:self,urls:urls,detail:L("本地终端"),zone:FileDropZone(icon:"terminal",
                title:option ? L("仅插入文件名") : L("插入本地转义路径"),target:text,
                hint:L("松手插入命令行，按住 ⌥ 仅插入文件名")))
            return true
        }
        onFocusRequest?()
        window?.makeFirstResponder(self)
        mirrorInput(.paste(text))
        sendPasteText(text)
        return true
    }
    private func endFileDrag() {
        localDropPreview?.dismiss(); localDropPreview = nil; onFilesExit?()
    }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        guard handleFileDrag(sender,perform:false) else { endFileDrag(); return [] }
        return .copy
    }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender:NSDraggingInfo?) { endFileDrag() }
    override func draggingEnded(_ sender:NSDraggingInfo) { endFileDrag() }
    override func concludeDragOperation(_ sender:NSDraggingInfo?) { endFileDrag() }
    override func prepareForDragOperation(_ sender:NSDraggingInfo) -> Bool { draggingEntered(sender) == .copy }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        defer { endFileDrag() }
        return handleFileDrag(sender,perform:true)
    }
    func pasteDroppedText(_ text:String,focus:Bool = true,mirror:Bool = true) {
        guard acceptsInput,offlineInput == nil,extVt == nil else { return }
        if focus { onFocusRequest?(); window?.makeFirstResponder(self) }
        if mirror { mirrorInput(.paste(text)) }; sendPasteText(text)
    }
    override func selectAll(_ sender: Any?) {
        guard let vt = self.vt else { return }
        hb_vt_lock(vt)
        var r: Int32 = 0, c: Int32 = 0
        hb_vt_size(vt, &r, &c)
        let sb = Int(hb_vt_scrollback_count(vt))
        hb_vt_unlock(vt)
        selAnchor = SelPt(row: -sb, col: 0)
        selCaret = SelPt(row: Int(r) - 1, col: Int(c))
        selectionDidChange(); poke()
    }
    func clearSelection() {
        endHistoryDrag()
        selAnchor = nil; selCaret = nil; selectionDidChange(); poke()
    }

    // ---- Native accessibility: visible VT text, without a second input buffer ----
    private func accessibleScreen() -> TerminalAccessibleScreen {
        let visibleRows = rows()
        guard let vt else { return TerminalAccessibleScreen(vt: nil, visibleRows: 0, scrollOffset: 0) }
        if let cache = accessibilityCache, cache.vt == vt, cache.rows == visibleRows,
           cache.offset == scrollOff, cache.screen.generation == hb_vt_generation(vt) { return cache.screen }
        let screen = TerminalAccessibleScreen(vt: vt, visibleRows: visibleRows, scrollOffset: scrollOff)
        accessibilityCache = (vt, visibleRows, scrollOff, screen)
        return screen
    }
    override func accessibilityValue() -> Any? { accessibleScreen().text }
    override func accessibilityNumberOfCharacters() -> Int { accessibleScreen().length }
    override func accessibilityVisibleCharacterRange() -> NSRange {
        NSRange(location: 0, length: accessibleScreen().length)
    }
    override func accessibilityString(for range: NSRange) -> String? {
        accessibleScreen().substring(range)
    }
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessibleScreen().substring(range).map { NSAttributedString(string: $0, attributes: [.font: font]) }
    }
    override func accessibilityLine(for index: Int) -> Int { accessibleScreen().line(for: index) }
    override func accessibilityRange(forLine line: Int) -> NSRange { accessibleScreen().range(forLine: line) }
    override func accessibilityRange(for index: Int) -> NSRange {
        let screen = accessibleScreen()
        guard index >= 0, index < screen.length else { return NSRange(location: NSNotFound, length: 0) }
        return (screen.text as NSString).rangeOfComposedCharacterSequence(at: index)
    }
    override func accessibilityInsertionPointLineNumber() -> Int {
        let screen = accessibleScreen()
        let line = screen.cursorRow - screen.firstRow
        return screen.lines.indices.contains(line) ? line : NSNotFound
    }
    override func accessibilitySelectedTextRange() -> NSRange {
        let screen = accessibleScreen()
        if hasSel, !blockSel, let anchor = selAnchor, let caret = selCaret {
            let (start, end) = (anchor.row, anchor.col) <= (caret.row, caret.col) ? (anchor, caret) : (caret, anchor)
            if let low = screen.offset(row: start.row, column: start.col),
               let high = screen.offset(row: end.row, column: end.col), high >= low {
                return NSRange(location: low, length: high - low)
            }
        }
        return NSRange(location: screen.offset(row: screen.cursorRow, column: screen.cursorColumn) ?? NSNotFound, length: 0)
    }
    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        let screen = accessibleScreen()
        guard screen.valid(range), let start = screen.position(at: range.location),
              let end = screen.position(at: range.location + range.length) else { return }
        blockSel = false
        selAnchor = SelPt(row: start.row, col: start.column)
        selCaret = SelPt(row: end.row, col: end.column)
        selectionDidChange(); poke()
    }
    override func accessibilitySelectedTextRanges() -> [NSValue]? {
        let range = accessibilitySelectedTextRange()
        return range.location == NSNotFound ? [] : [NSValue(range: range)]
    }
    override func setAccessibilitySelectedTextRanges(_ ranges: [NSValue]?) {
        guard let ranges, ranges.count == 1 else { return }
        setAccessibilitySelectedTextRange(ranges[0].rangeValue)
    }
    override func accessibilitySelectedText() -> String? {
        guard !blockSel else { return nil }
        return accessibleScreen().substring(accessibilitySelectedTextRange())
    }
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        let screen = accessibleScreen()
        guard screen.valid(range), let window else { return .zero }
        var result = NSRect.null
        let matching = screen.glyphs.filter { NSIntersectionRange($0.range, range).length > 0 }
        let points = matching.map { ($0.row, $0.column, $0.width) }
        let caret = screen.position(at: range.location)
        let cells = points.isEmpty ? caret.map { [($0.row, $0.column, $0.width)] } ?? [] : points
        for (row, column, width) in cells {
            let rect = NSRect(x: geom.padX + CGFloat(column) * geom.cellW,
                              y: geom.padY + CGFloat(row - screen.firstRow) * geom.cellH,
                              width: CGFloat(width) * geom.cellW, height: geom.cellH)
            result = result.union(rect)
        }
        guard !result.isNull else { return .zero }
        return window.convertToScreen(convert(result, to: nil))
    }
    override func accessibilityRange(for point: NSPoint) -> NSRange {
        guard let window else { return NSRange(location: NSNotFound, length: 0) }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local) else { return NSRange(location: NSNotFound, length: 0) }
        let (row, column) = geom.cellAt(local), screen = accessibleScreen()
        guard let index = screen.offset(row: row + screen.firstRow, column: max(0, column)), index < screen.length else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return (screen.text as NSString).rangeOfComposedCharacterSequence(at: index)
    }
    override func isAccessibilityFocused() -> Bool { window?.firstResponder === self }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { onFocusRequest?(); window?.makeFirstResponder(self) }
    }
    override func accessibilityHelp() -> String? {
        if extVt != nil && !extWritable { return L("只读终端；可阅读输出，不能向远端输入") }
        if !acceptsInput { return L("会话已结束；仍可阅读和选择输出") }
        return L("终端输出来自当前可见屏幕；聚焦后可直接输入命令")
    }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        // Setting AXValue would replace a document in an editor, not send a
        // terminal command. Keep all actual input on the existing VT/IME path.
        if [#selector(setAccessibilityValue(_:)), #selector(setAccessibilitySelectedText(_:))].contains(selector) { return false }
        return super.isAccessibilitySelectorAllowed(selector)
    }
    private func cancelAccessibilityUpdate() {
        accessibilityTimer?.invalidate(); accessibilityTimer = nil
    }
    private func scheduleAccessibilityUpdate() {
        guard accessibilityTimer == nil, displayVisible else { return }
        let timer = Timer(timeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.accessibilityTimer = nil
            guard self.displayVisible else { return }
            let text = self.accessibleScreen().text
            guard text != self.accessibilityLastText else { return }
            self.accessibilityLastText = text
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
        accessibilityTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // ---- NSTextInputClient ----
    func insertText(_ string: Any, replacementRange r: NSRange) {
        let str = (string as? NSAttributedString)?.string
            ?? (string as? String) ?? ""
        unmarkText()
        guard acceptsInput else { return }
        for scalar in str.unicodeScalars {
            mirrorInput(.unichar(scalar.value, 0))
            sendUnichar(scalar.value, 0)
        }
    }
    func setMarkedText(_ string: Any, selectedRange: NSRange,
                       replacementRange: NSRange) {
        guard acceptsInput else { unmarkText(); return }
        revealInputLine()
        if let a = string as? NSAttributedString {
            markedText = NSMutableAttributedString(attributedString: a)
        } else {
            markedText = NSMutableAttributedString(string: string as? String ?? "")
        }
        markedRng = markedText.length > 0
            ? NSRange(0..<markedText.length)
            : NSRange(location: NSNotFound, length: 0)
        poke()
    }
    func unmarkText() {
        markedText = NSMutableAttributedString()
        markedRng = NSRange(location: NSNotFound, length: 0)
        poke()
    }
    func hasMarkedText() -> Bool { markedRng.location != NSNotFound }
    func markedRange() -> NSRange { markedRng }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.font, .foregroundColor, .underlineStyle]
    }
    func attributedSubstring(forProposedRange range: NSRange,
                             actualRange: NSRangePointer?)
        -> NSAttributedString? {
        guard range.location != NSNotFound,
              range.location < markedText.length else { return nil }
        let r = NSIntersectionRange(range, NSRange(0..<markedText.length))
        actualRange?.pointee = r
        return markedText.attributedSubstring(from: r)
    }
    func characterIndex(for point: NSPoint) -> Int {
        Int(point.x / max(geom.cellW, 1))
    }
    func firstRect(forCharacterRange range: NSRange,
                   actualRange: NSRangePointer?) -> NSRect {
        let rc = geom.cellRect(row: Int(curRow), col: Int(curCol))
        let wr = convert(rc, to: nil)
        return window?.convertToScreen(wr) ?? wr
    }
    override func doCommand(by selector: Selector) {
        guard acceptsInput else { return }
        if selector == #selector(insertNewline(_:)) || selector == #selector(insertLineBreak(_:)) ||
           selector == #selector(insertNewlineIgnoringFieldEditor(_:)) {
            // Accepting an IME candidate must not also execute a shell command.
            guard !hasMarkedText() else { return }
            mirrorInput(.key(KeyMap.HB_KEY_ENTER, 0))
            sendSpecial(KeyMap.HB_KEY_ENTER, 0)
        } else if selector == #selector(cancelOperation(_:)) {
            if (window as? MainWindow)?.dismissTopOverlay() == true { return }
            mirrorInput(.key(4, 0))
            sendSpecial(4, 0)
        } else if selector == #selector(deleteBackward(_:)) {
            mirrorInput(.key(3, 0))
            sendSpecial(3, 0)
        }
    }
}
