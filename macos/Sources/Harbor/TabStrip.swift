import AppKit
import CoreText
import CHarbor
import HarborKit

/// Adaptive native tabs. Stable cells own their keyboard/AX controls; only their
/// frames animate, so resizing never rebuilds sessions or loses button focus.
final class TabStrip: NSView {
    var tabs: [TermTab] = [] { didSet {
        let ids = Set(tabs.map(\.id)); titleMeasurements = titleMeasurements.filter { ids.contains($0.key) }
        if let dragID,!tabs.contains(where:{ $0.id == dragID && $0 === dragTab }) { cancelDrag() }
        validateTerminalDragSource()
        if let renamingID, !tabs.contains(where: { $0.id == renamingID }) { cells[renamingID]?.finishRename(commit:false); self.renamingID = nil }
        revealSelected()
    } }
    var selected = 0 { didSet { if selected != oldValue { revealSelected() } } }
    var displayMode: TabDisplayMode = .auto { didSet { if displayMode != oldValue { revealSelected() } } }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onReorder: ((Int, Int) -> Void)?
    let newButton = TitlebarIconButton()
    private let overflowButton = TitlebarIconButton()
    private let pinned = TabClip(), scrolling = TabClip()
    private var cells: [UUID: TabCell] = [:]
    private var exposedActions = Set<UUID>()
    private(set) var renamingID: UUID?
    private var scrollOffset: CGFloat = 0
    private var dragID: UUID?
    private var dragStart:NSPoint?
    private var dragged = false
    private var dragPointCovered = false
    private weak var dragTab:TermTab?,dragCell:TabCell?,dragWindow:NSWindow?
    private var windowDrag:TabWindowDrag?
    var hasWindowTabDrag:Bool { windowDrag?.isExternal == true }
    var isTrackingTabDrag:Bool { dragID != nil }
    private var windowInsertion:Int?
    private let insertionMarker = PassView()
    private struct ClosePress {
        weak var cell:TabCell?
        weak var tab:TermTab?
        weak var window:NSWindow?
        var middle = false
    }
    private var closePress:ClosePress?
    private(set) var terminalDragSource:UUID?
    private(set) var terminalMergeTarget:UUID?
    func setTerminalMergeTarget(_ id:UUID?) {
        let next = id.flatMap { value -> UUID? in
            guard value != terminalDragSource,let target = tabs.first(where:{ $0.id == value }) as? WsTab,
                  target.ws.model.canSplit else { return nil }
            return value
        }
        guard next != terminalMergeTarget else { return }
        let previous = terminalMergeTarget;terminalMergeTarget = next
        if let previous { cells[previous]?.setMergeTarget(false,animated:true) }
        if let next { cells[next]?.setMergeTarget(true,animated:true) }
    }
    func setTerminalDragSource(_ id:UUID?) {
        let next = id.flatMap { value in tabs.contains(where:{ $0.id == value }) ? value : nil }
        guard terminalDragSource != next else { return }
        let previous = terminalDragSource;terminalDragSource = next
        if terminalMergeTarget == next { setTerminalMergeTarget(nil) }
        for id in [previous,next].compactMap({ $0 }) {
            if let cell = cells[id] { applyDragOpacity(cell,id:id) }
        }
    }
    private func applyDragOpacity(_ cell:TabCell,id:UUID) {
        CATransaction.begin();CATransaction.setDisableActions(true)
        cell.layer?.removeAnimation(forKey:"opacity")
        cell.alphaValue = terminalDragSource == id ? 0.45 : 1
        CATransaction.commit()
    }
    private func validateTerminalDragSource() {
        if let target = terminalMergeTarget {
            let valid = (tabs.first(where:{ $0.id == target }) as? WsTab)?.ws.model.canSplit == true
            if !valid { setTerminalMergeTarget(nil) }
        }
        guard let id = terminalDragSource else { return }
        if !tabs.contains(where:{ $0.id == id }) { cancelDrag();return }
        if let window = window as? MainWindow,!window.canDragTerminalTab(id),!hasWindowTabDrag {
            if windowDrag != nil { window.clearTabDockPresentation();setTerminalDragSource(nil);window.workspaceDragCursor.clear() }
            else { window.cancelDocking() }
        }
    }
    func cancelDragTracking() {
        if let windowDrag {
            self.windowDrag = nil; windowDrag.cancel()
            (window as? MainWindow)?.clearTabDockPresentation()
            (window as? MainWindow)?.workspaceDragCursor.clear()
        }
        closePress=nil;dragID=nil;dragStart=nil;dragged=false;dragPointCovered=false;dragTab=nil;dragCell=nil;dragWindow=nil
        setTerminalMergeTarget(nil);setTerminalDragSource(nil)
    }
    private func cancelDrag() {
        if dragID != nil || terminalDragSource != nil { (window as? MainWindow)?.cancelDocking() }
        cancelDragTracking()
    }
    override var isHidden:Bool { didSet { if isHidden { cancelDrag() } } }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { cancelDrag() }
        super.viewWillMove(toSuperview:newSuperview)
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor = (superview is WindowChromeBar ? NSColor.clear : Theme.c("titlebar").color).cgColor
        CATransaction.commit()
    }
    private var hoverIdx: Int? { didSet { if hoverIdx != oldValue { refreshCloseHover() } } }
    private var hoverClose = false { didSet { if hoverClose != oldValue { refreshCloseHover() } } }
    private func refreshCloseHover() {
        for (index,tab) in tabs.enumerated() { cells[tab.id]?.closeHovered = hoverIdx == index && hoverClose }
    }
    private var observer: NSObjectProtocol?
    private var closeObservers:[NSObjectProtocol] = []
    private var animateLayout = false
    private var previousIDs = Set<UUID>()
    private var frameTargets:[UUID:NSRect] = [:]
    private var plusTarget:NSRect?
    private struct TitleMeasurement {
        let title:String
        var regular:CGFloat?, selected:CGFloat?
    }
    private var titleMeasurements:[UUID:TitleMeasurement] = [:]
    #if DEBUG
    private(set) var titleMeasurementCount = 0, frameAnimationCount = 0, cellConfigurationCount = 0
    #endif
    private(set) var sharingDots: [UUID: SharingStatusDot] = [:]
    override var isFlipped: Bool { true }
    static let titleFont = NSFont.systemFont(ofSize: 13)
    private static let selectedTitleFont: NSFont = {
        // NSFont.Weight rounds intermediate values to named system weights.
        // Address the variable font axis directly for the reference's CSS 550.
        let descriptor = titleFont.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [NSNumber(value: 0x77676874):550]])
        return NSFont(descriptor: descriptor,size: 13) ?? .systemFont(ofSize: 13,weight: .semibold)
    }()
    static func fontForTitle(selected: Bool) -> NSFont { selected ? selectedTitleFont : titleFont }
    private func isTerminal(_ tab: TermTab) -> Bool { tab is WsTab || tab is SSHTab }
    private func actions(_ index: Int) -> [String] {
        if tabs[index] is SFTPTab { return index == selected ? ["sftp-reset"] : [] }
        guard index == selected, let workspace = tabs[index] as? WsTab,
              !workspace.ws.isWorkspace, let leaf = workspace.ws.focusedLeaf, leaf.session != nil else { return [] }
        return (leaf.wsDead ? ["reconnect"] : []) + ["share"]
    }
    private func dot(_ index: Int) -> Theme.RGBA? {
        let tab = tabs[index]
        if tab.shareOn { return Theme.dotShare }
        guard let ws = tab as? WsTab, let badge = ws.badgeGlyph else { return nil }
        return badge.0 == "×" ? Theme.dotErr : badge.0 == "✓" ? Theme.dotOk : Theme.dotPend
    }
    private func titleWidth(_ tab:TermTab,selected:Bool,title:String? = nil) -> CGFloat {
        let title = title ?? tab.title
        var measured = titleMeasurements[tab.id].flatMap { $0.title == title ? $0 : nil } ?? TitleMeasurement(title:title)
        if let width = selected ? measured.selected : measured.regular { return width }
        let width = (title as NSString).size(withAttributes:[.font:Self.fontForTitle(selected:selected)]).width
        if selected { measured.selected = width } else { measured.regular = width }
        titleMeasurements[tab.id] = measured
        #if DEBUG
        titleMeasurementCount += 1
        #endif
        return width
    }
    private struct LayoutSnapshot {
        let titles:[String], dots:[Theme.RGBA?], actions:[[String]], collapsed:Set<Int>, geometry:TabStripLayout
    }
    private func layoutSnapshot() -> LayoutSnapshot {
        let titles = tabs.map(\.title), dots = tabs.indices.map { dot($0) }, actions = tabs.indices.map { self.actions($0) }
        let widths = tabs.enumerated().map { index,tab -> CGFloat in
            if tab.id == renamingID { return 180 }
            return max(index == selected ? 156 : 0,TabItemLayout.idealWidth(
                titleWidth:min(180,titleWidth(tab,selected:index == selected,title:titles[index])),
                hasDot:dots[index] != nil,closable:tab.closable,actions:actions[index].count))
        }
        let pinned = tabs.prefix { !$0.closable }.count
        let compact = displayMode.collapsed(widths:widths,available:bounds.width-36,selected:selected,pinned:pinned)
            .filter { tabs[$0].id != renamingID }
        let geometry = TabStripLayout(width:bounds.width,height:bounds.height,
            idealWidths:widths.enumerated().map { compact.contains($0.offset)
                ? TabItemLayout.collapsedWidth(actions:exposedActions.contains(tabs[$0.offset].id) ? actions[$0.offset].count : 0) : $0.element },
            pinnedCount:pinned,offset:scrollOffset,compress:false)
        return LayoutSnapshot(titles:titles,dots:dots,actions:actions,collapsed:compact,geometry:geometry)
    }
    private var collapsed:Set<Int> { layoutSnapshot().collapsed }
    private var geometry:TabStripLayout { layoutSnapshot().geometry }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.hbBgResolver = { [weak self] in
            (self?.superview is WindowChromeBar ? NSColor.clear : Theme.c("titlebar").color).cgColor
        }
        setAccessibilityIdentifier("tab-strip")
        addSubview(pinned); addSubview(scrolling)
        for (button, icon, id, label, action) in [
            (newButton, "plus", "tab-new", L("新建标签页"), #selector(newTab)),
            (overflowButton, "chevron-d", "tab-overflow", L("所有会话标签页"), #selector(showOverflow))] {
            button.image = hbIcon(icon, size: 17, tint: Theme.dyn("titlebarText"))
            button.imagePosition = .imageOnly
            button.setAccessibilityIdentifier(id); button.setAccessibilityLabel(label); button.toolTip = label
            button.target = self; button.action = action; addSubview(button)
        }
        newButton.image = nil; newButton.title = "+"
        newButton.font = NSFont(name: "Arial", size: 19) ?? .systemFont(ofSize: 19)
        newButton.contentTintColor = Theme.dyn("titlebarText"); newButton.imagePosition = .noImage
        newButton.highlightsForegroundOnHover = true
        overflowButton.isHidden = true
        insertionMarker.wantsLayer = true; insertionMarker.layer?.hbBg = "blue"; insertionMarker.layer?.cornerRadius = 1.5
        insertionMarker.isHidden = true; insertionMarker.setAccessibilityElement(false); addSubview(insertionMarker)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, note.object as? NSWindow === self.window else { return }
            self.cells.values.forEach { $0.refreshActions() }
        }
        for name in [NSWindow.didResignKeyNotification,NSWindow.willCloseNotification,NSWindow.didMiniaturizeNotification] {
            closeObservers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                guard let self,note.object as? NSWindow === self.window else { return }
                self.closePress=nil;self.cancelDrag()
            })
        }
    }
    required init?(coder: NSCoder) { nil }
    deinit {
        metadataRefresh?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        closeObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    override func viewDidHide() { super.viewDidHide();closePress=nil;cancelDrag() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // Let the titlebar own whitespace, while actual tab cells and controls
        // retain selection, reordering and their native button actions.
        if hit === self || hit === pinned || hit === scrolling { return nil }
        return hit
    }
    private var metadataRefresh: DispatchWorkItem?
    #if DEBUG
    private(set) var metadataPublicationCount = 0
    #endif
    func scheduleMetadataRefresh() {
        guard metadataRefresh == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.metadataRefresh = nil
            self.reloadMetadata()
        }
        metadataRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: work)
    }
    func reloadMetadata() {
        #if DEBUG
        metadataPublicationCount += 1
        #endif
        validateTerminalDragSource(); revealSelected()
    }
    private func revealSelected() {
        metadataRefresh?.cancel(); metadataRefresh = nil
        scrollOffset = geometry.offsetRevealing(selected)
        animateLayout = true; needsLayout = true
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); scrollOffset = geometry.offsetRevealing(selected); needsLayout = true }
    override func layout() {
        super.layout()
        let snapshot = layoutSnapshot(), g = snapshot.geometry, compact = snapshot.collapsed
        scrollOffset = g.offset
        pinned.frame = NSRect(x: 0, y: 0, width: g.viewport.minX, height: bounds.height)
        scrolling.frame = g.viewport
        let ids = Set(tabs.map(\.id)), entering = ids.subtracting(previousIDs)
        exposedActions.formIntersection(ids)
        for id in cells.keys.filter({ !ids.contains($0) }) {
            cells.removeValue(forKey:id)?.removeFromSuperview(); frameTargets.removeValue(forKey:id)
        }
        let animate = animateLayout && window?.isVisible == true && !ViewEntrance.reduceMotion
        animateLayout = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? (entering.isEmpty ? 0.24 : 0.3) : 0
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            if plusTarget != g.plus || ViewEntrance.reduceMotion {
                if animate { newButton.animator().frame = g.plus } else { newButton.frame = g.plus }
                plusTarget = g.plus
            }
            for (index, tab) in tabs.enumerated() {
                let cell = cells[tab.id] ?? TabCell(tab: tab, strip: self)
                cells[tab.id] = cell
                let parent = index < g.pinnedCount ? pinned : scrolling
                let reparented = cell.superview !== parent
                if reparented { parent.addSubview(cell) }
                let changed = cell.configure(tab:tab,selected:index == selected,collapsed:compact.contains(index),terminal:isTerminal(tab),
                                             dot:snapshot.dots[index],actions:snapshot.actions[index],title:snapshot.titles[index])
                if changed {
                    cell.needsLayout = true
                    #if DEBUG
                    cellConfigurationCount += 1
                    #endif
                }
                cell.setMergeTarget(terminalMergeTarget == tab.id,animated:false)
                let target = g.rects[index].offsetBy(dx: -parent.frame.minX, dy: 0)
                let hidden = !target.intersects(parent.bounds)
                if cell.isHidden != hidden { cell.isHidden = hidden }
                // Repeated metadata/layout notifications must not restart or
                // snap an in-flight transition whose destination is unchanged.
                if frameTargets[tab.id] != target || reparented || ViewEntrance.reduceMotion {
                    if animate && tab.id != renamingID {
                        if entering.contains(tab.id) {
                            cell.frame = NSRect(x:target.minX-6,y:target.minY,width:0,height:target.height)
                            if terminalDragSource != tab.id { cell.alphaValue = 0;cell.animator().alphaValue = 1 }
                        }
                        cell.transition(to: target, duration: context.duration,
                                        timing: context.timingFunction)
                        #if DEBUG
                        frameAnimationCount += 1
                        #endif
                    } else {
                        cell.layer?.removeAnimation(forKey: "bounds")
                        cell.layer?.removeAnimation(forKey: "position")
                        cell.frame = target
                    }
                    frameTargets[tab.id] = target
                }
                if terminalDragSource == tab.id { applyDragOpacity(cell,id:tab.id) }
            }
        }
        overflowButton.frame = g.overflow ?? .zero; overflowButton.isHidden = g.overflow == nil
        if let windowInsertion {
            insertionMarker.frame = NSRect(x:g.insertionX(at:windowInsertion)-1.5,y:(bounds.height-28)/2,width:3,height:28)
        }
        sharingDots = cells.compactMapValues { $0.sharingDot }
        previousIDs = ids
        refreshCloseHover()
    }
    fileprivate func select(_ id: UUID) { if let index = tabs.firstIndex(where: { $0.id == id }) { onSelect?(index) } }
    fileprivate func actionsChanged(_ id: UUID, visible: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), !actions(index).isEmpty else { return }
        if visible { exposedActions.insert(id) } else { exposedActions.remove(id) }
        scrollOffset = geometry.offsetRevealing(selected)
        animateLayout = true; needsLayout = true
    }
    private func dragIndex(for event:NSEvent)->Int? {
        guard let window,window === dragWindow,window.isVisible,!window.isMiniaturized,event.window === window,
              let tab=dragTab,let cell=dragCell,tab.closable,cell.isEnabled,
              !isHiddenOrHasHiddenAncestor,!cell.isHiddenOrHasHiddenAncestor,
              cell.window === window,cell.isDescendant(of:self),cells[tab.id] === cell else { return nil }
        return tabs.firstIndex { $0 === tab }
    }
    fileprivate func beginDrag(_ cell:TabCell,tab:TermTab,event:NSEvent) {
        closePress=nil
        guard event.type == .leftMouseDown,let window,window.isVisible,!window.isMiniaturized,event.window === window,
              cell.window === window,cell.isEnabled,!cell.isHiddenOrHasHiddenAncestor,!isHiddenOrHasHiddenAncestor,
              cells[tab.id] === cell,cell.isDescendant(of:self),let index=tabs.firstIndex(where:{ $0 === tab }),
              let root=window.contentView,root.hitTest(root.convert(event.locationInWindow,from:nil)) === cell else { cancelDrag();return }
        if tab.closable {
            dragTab=tab;dragCell=cell;dragWindow=window
            dragID=tab.id;dragStart=event.locationInWindow;dragged=false;dragPointCovered=false
        }
        else { onSelect?(index) }
    }
    fileprivate func cancelPointerTracking(for cell:TabCell) {
        cancelClose(for:cell)
        if dragCell === cell { cancelDrag() }
    }
    fileprivate func cancelClose(for cell:TabCell,preservingMiddle:Bool = false) {
        if closePress?.cell === cell,!(preservingMiddle && closePress?.middle == true) { closePress=nil }
    }
    private func closeIndex(cell:TabCell,tab:TermTab,event:NSEvent,middle:Bool = false)->Int? {
        guard let window,window.isVisible,event.window === window,
              !isHiddenOrHasHiddenAncestor,!cell.isHiddenOrHasHiddenAncestor,cell.isEnabled,
              cell.window === window,cell.isDescendant(of:self),cells[tab.id] === cell,
              let index=tabs.firstIndex(where:{ $0 === tab }),tab.closable,
              (middle || !collapsed.contains(index)),
              (middle ? cell.bounds.contains(cell.convert(event.locationInWindow,from:nil)) :
                layoutFor(index).close?.contains(convert(event.locationInWindow,from:nil)) == true),
              let root=window.contentView,let hit=root.hitTest(root.convert(event.locationInWindow,from:nil)),
              hit === cell || (middle && hit.isDescendant(of:cell)) else { return nil }
        return index
    }
    fileprivate func beginClose(_ cell:TabCell,tab:TermTab,event:NSEvent) {
        closePress=nil
        let middle = event.type == .otherMouseDown && event.buttonNumber == 2
        guard (event.type == .leftMouseDown || middle),closeIndex(cell:cell,tab:tab,event:event,middle:middle) != nil else { return }
        // Close presses never enter tab selection, reorder or terminal docking.
        cancelDragTracking()
        closePress=ClosePress(cell:cell,tab:tab,window:window,middle:middle)
    }
    fileprivate func endPress(from cell:TabCell?,event:NSEvent) {
        if let press=closePress {
            closePress=nil
            guard (press.middle ? event.type == .otherMouseUp && event.buttonNumber == 2 : event.type == .leftMouseUp),let original=press.cell,
                  cell == nil || cell === original,let tab=press.tab,press.window === window,
                  let index=closeIndex(cell:original,tab:tab,event:event,middle:press.middle) else { return }
            onClose?(index)
            return
        }
        if let cell,let original=dragCell,cell !== original { cancelDrag();return }
        finishDrag(with:event)
    }
    fileprivate func perform(_ action: String, for id: UUID) {
        if action == "sftp-reset", tabs.indices.contains(selected),
           let tab = tabs[selected] as? SFTPTab, tab.id == id {
            tab.sftp.reset(feedbackIn: self)
            return
        }
        guard let index = tabs.firstIndex(where: { $0.id == id }), index == selected,
              let ws = tabs[index] as? WsTab, !ws.ws.isWorkspace, let leaf = ws.ws.focusedLeaf else { return }
        switch action {
        case "split-right": _ = ws.ws.splitFocused(horizontal:true); reloadMetadata()
        case "split-down": _ = ws.ws.splitFocused(horizontal:false); reloadMetadata()
        case "watch": leaf.openWatch()
        case "share":
            guard let session = leaf.session else { return }
            ShareDialog.present(sess: session, title: leaf.shareTitle, host: leaf.shareHost, in: window as? MainWindow)
        case "reconnect": leaf.wsReconnect()
        default: break
        }
    }
    func contextEntries(for tab: TermTab) -> [VMenuEntry] {
        guard tab.closable, !(tab is NewTab), !(tab is SFTPTab) else { return [] }
        let valid = { [weak self, weak tab] in
            guard let self, let tab else { return false }
            return self.tabs.contains { $0 === tab }
        }
        func entry(_ title: String, _ icon: String, shortcut: String? = nil, badge: String? = nil, red: Bool = false, _ action: @escaping () -> Void) -> VMenuEntry {
            VMenuEntry(title, red:red, icon:icon, shortcut:shortcut, badge:badge, validate:valid, fire:action)
        }
        var result: [VMenuEntry] = []
        if let ws=tab as? WsTab,ws.collaboration != nil {
            result += [entry(L("协作画布"),"grid") { [weak self,weak ws] in guard let ws else { return }; self?.select(ws.id); ws.collaboration?.showDesign() },.separator]
        }
        let single = (tab as? WsTab).flatMap { !$0.ws.isWorkspace && $0.ws.focusedLeaf?.session != nil ? $0 : nil }
        if single != nil {
            result += [entry(L("复制窗口"),"copy") { [weak self,weak tab] in
                guard let tab else { return }; (self?.window as? MainWindow)?.duplicateTab(tab,inNewWindow:false)
            }, entry(L("复制窗口到新窗口"),"extWin") { [weak self,weak tab] in
                guard let tab else { return }; (self?.window as? MainWindow)?.duplicateTab(tab,inNewWindow:true)
            }, .separator]
        }
        if let leaf=single?.ws.focusedLeaf,leaf.session?.alive == true {
            result += [entry(leaf.recordingOn ? L("停止录制") : L("开始录制…"),"terminal") { [weak leaf,weak self] in
                guard let leaf else { return };TerminalRecordingActions.toggle(leaf,in:self?.window)
            },.separator]
        }
        if let ssh=single?.ws.focusedLeaf as? SSHTab,ssh.conn.persistentEnabled {
            result += [entry(L("持久会话…"),"terminal") { [weak ssh] in ssh?.openPersistentSession() },.separator]
        }
        if let desktop = tab as? DesktopTab {
            result += [entry(desktop.independentWindow ? L("收回原 Tab") : L("移至独立窗口"),desktop.independentWindow ? "shrink" : "extWin") { [weak desktop] in
                guard let desktop else { return }
                if desktop.independentWindow { desktop.returnToEmbeddedWindow() }
                else { desktop.moveToIndependentWindow() }
            }]
            if desktop.supportsRemoteApp {
                result.append(entry(desktop.remoteAppActive ? L("退出融合模式") : L("融合窗口模式 (RAIL)"),"grid") { [weak desktop] in
                    guard let desktop else { return }
                    if desktop.remoteAppActive { desktop.exitRemoteApp() } else { desktop.configureRemoteApp() }
                })
            }
            result.append(.separator)
        }
        result.append(entry(L("重命名 Tab 名"),"edit") { [weak self,weak tab] in if let tab { self?.beginRename(tab) } })
        result.append(.separator)
        if let ws = single {
            result += [entry(L("横排分屏"),"cols",shortcut:shortcutLabel("split-right")) { [weak self,weak ws] in guard let ws else { return }; self?.select(ws.id); _ = ws.ws.splitFocused(horizontal:true) },
                entry(L("竖排分屏"),"rows",shortcut:shortcutLabel("split-down")) { [weak self,weak ws] in guard let ws else { return }; self?.select(ws.id); _ = ws.ws.splitFocused(horizontal:false) },
                entry(L("会话监控配置"),"eye",badge:ws.ws.focusedLeaf?.watchOn == true ? L("已开") : nil) { [weak self,weak ws] in guard let ws else { return }; self?.select(ws.id); ws.ws.focusedLeaf?.openWatch() }, .separator]
        }
        result.append(entry(L("关闭"),"x",red:true) { [weak self,weak tab] in
            guard let self,let tab,let index = self.tabs.firstIndex(where: { $0 === tab }) else { return }; self.onClose?(index)
        })
        return result
    }
    private func shortcutLabel(_ id:String) -> String? {
        ShortcutKit.shared.rows.first { $0.id == id && !$0.key.isEmpty }
            .map { ShortcutTable.label(key:$0.key,mods:$0.mods) }
    }
    func backgroundContextEntries() -> [VMenuEntry] {
        guard let owner = window as? MainWindow else { return [] }
        return backgroundContextEntries(stack:owner.closedSessionStack) { [weak owner] in owner?.reopenClosedTab() }
    }
    func backgroundContextEntries(stack:ClosedSessionStack, reopen:@escaping () -> Void) -> [VMenuEntry] {
        let tab = stack.latest?.tab
        let title = [tab?.customTitle, tab?.title].compactMap { $0?.trimmingCharacters(in:.whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let label = title.map { String(format:L("重新打开「%@」"),$0) } ?? L("重新打开上次关闭的标签页")
        return [VMenuEntry(label,enabled:tab != nil,icon:"refresh",shortcut:shortcutLabel("reopen-tab"),
                           validate:{ [weak stack, id = tab?.id] in id != nil && stack?.latest?.tab.id == id },fire:reopen),
                .separator,
                VMenuEntry(L("新建标签页"),icon:"plus",shortcut:shortcutLabel("new-local")) { [weak self] in self?.newTab() }]
    }
    override func rightMouseDown(with event:NSEvent) {
        guard renamingID == nil else { return }
        let entries = backgroundContextEntries()
        if !entries.isEmpty { VMenu.show(anchor:self,entries:entries,style:.titlebar,point:convert(event.locationInWindow,from:nil)) }
    }
    fileprivate func showContext(for tab: TermTab, cell: TabCell, event: NSEvent) {
        let entries = contextEntries(for:tab)
        guard !entries.isEmpty, renamingID == nil else { return }
        cancelDragTracking()
        let point = cell.convert(event.locationInWindow,from:nil)
        VMenu.show(anchor:cell,entries:entries,style:.titlebar,point:NSPoint(x:point.x,y:cell.bounds.maxY))
    }
    func beginRename(_ tab: TermTab) {
        guard tabs.contains(where: { $0 === tab }), tab.closable else { return }
        VMenu.close(); cancelDragTracking()
        if let old = renamingID { cells[old]?.finishRename(commit:true) }
        renamingID = tab.id; animateLayout = false
        scrollOffset = geometry.offsetRevealing(tabs.firstIndex(where: { $0 === tab })!)
        needsLayout = true; layoutSubtreeIfNeeded()
        cells[tab.id]?.beginRename()
    }
    @discardableResult func cancelRename() -> Bool {
        guard let renamingID,let cell = cells[renamingID],cell.renameField != nil else { return false }
        cell.finishRename(commit:false); return true
    }
    fileprivate func endRename(_ tab: TermTab) {
        guard renamingID == tab.id else { return }
        renamingID = nil; animateLayout = false; needsLayout = true
    }
    @objc private func newTab() { onNew?() }
    @objc private func showOverflow() {
        let menu = NSMenu(); menu.autoenablesItems = false
        for tab in tabs where tab.closable {
            let item = NSMenuItem(title: tab.title, action: #selector(selectOverflow(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = tab.id
            item.identifier = .init("tab-select-" + tab.id.uuidString)
            item.state = tabs.indices.contains(selected) && tabs[selected].id == tab.id ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: .zero, in: overflowButton)
    }
    @objc private func selectOverflow(_ item: NSMenuItem) { if let id = item.representedObject as? UUID { select(id) } }
    override func scrollWheel(with event: NSEvent) {
        guard geometry.maximumOffset > 0 else { super.scrollWheel(with: event); return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollOffset = min(geometry.maximumOffset, max(0, scrollOffset-delta*(event.hasPreciseScrollingDeltas ? 1 : 20)))
        needsLayout = true
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil); hoverIdx = geometry.hit(point)
        hoverClose = hoverIdx.flatMap { layoutFor($0).close }?.contains(point) ?? false
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = geometry.hit(point) else { return }
        if layoutFor(index).close?.contains(point) == true {
            if let cell=cells[tabs[index].id] { beginClose(cell,tab:tabs[index],event:event) }
            return
        }
        closePress=nil
        if let cell=cells[tabs[index].id] { beginDrag(cell,tab:tabs[index],event:event) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let id=dragID else { return }
        guard event.type == .leftMouseDragged,let from=dragIndex(for:event) else { cancelDrag();return }
        if let start=dragStart, hypot(event.locationInWindow.x-start.x,event.locationInWindow.y-start.y) < 10, !dragged { return }
        dragged=true
        if let main = window as? MainWindow {
            if windowDrag == nil { windowDrag = TabWindowDrag(source:main,tab:tabs[from]) }
            if windowDrag?.update(with:event) == true { return }
        }
        dragPointCovered = (window as? MainWindow)?.isDockPointCovered(event.locationInWindow) == true
        if (window as? MainWindow)?.dragTerminalTab(id,event:event,ended:false) == true { return }
        if dragPointCovered { return }
        let point = convert(event.locationInWindow, from: nil), g = geometry
        if point.x < g.viewport.minX+18 { scrollOffset = max(0, scrollOffset-14) }
        else if point.x > g.viewport.maxX-18 { scrollOffset = min(g.maximumOffset, scrollOffset+14) }
        needsLayout = true
        if let target=tabAt(event.locationInWindow),let to=tabs.firstIndex(where:{ $0 === target }),
           to != from,target.closable { onReorder?(from,to) }
    }
    override func mouseUp(with event: NSEvent) {
        endPress(from:nil,event:event)
    }
    override func otherMouseDown(with event:NSEvent) {
        guard event.buttonNumber == 2,let index = geometry.hit(convert(event.locationInWindow,from:nil)),
              let cell = cells[tabs[index].id] else { super.otherMouseDown(with:event);return }
        beginClose(cell,tab:tabs[index],event:event)
    }
    override func otherMouseUp(with event:NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseUp(with:event);return }
        endPress(from:nil,event:event)
    }
    private func finishDrag(with event:NSEvent) {
        guard dragID != nil else { return }
        guard event.type == .leftMouseUp,let index = dragIndex(for:event) else { cancelDrag();return }
        // Wait for release so a second press can still become a reorder or tear-off.
        if !dragged, let cell = dragCell, let tab = dragTab,
           let root = window?.contentView, root.hitTest(root.convert(event.locationInWindow,from:nil)) === cell,
           layoutFor(index).close?.contains(convert(event.locationInWindow,from:nil)) != true, event.clickCount == 2 {
            beginRename(tab)
            return
        }
        if dragged,windowDrag?.finish(with:event) == true { cancelDragTracking();return }
        if dragged && (dragPointCovered || (window as? MainWindow)?.isDockPointCovered(event.locationInWindow) == true) {
            cancelDrag();return
        }
        if let id=dragID {
            if dragged {
                if (window as? MainWindow)?.dragTerminalTab(id,event:event,ended:true) != true { select(id) }
            }
            else { select(id) }
        }
        cancelDragTracking()
    }
    func windowInsertionIndex(at windowPoint:NSPoint) -> Int? {
        guard let window = window as? MainWindow,window.isVisible,!window.isMiniaturized,window.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor,!window.isDockPointCovered(windowPoint) else { return nil }
        if let control = WindowOverlay.hit(in:window,at:windowPoint) as? NSControl, !(control is TabCell) { return nil }
        return geometry.insertionIndex(at:convert(windowPoint,from:nil))
    }
    func showWindowInsertion(_ index:Int?) {
        windowInsertion = index; insertionMarker.isHidden = index == nil
        needsLayout = true
    }
    func tabAt(_ windowPoint:NSPoint) -> TermTab? {
        guard let window,window.attachedSheet == nil,!isHiddenOrHasHiddenAncestor,
              let index=geometry.hit(convert(windowPoint,from:nil)),let cell=cells[tabs[index].id],
              cell.isEnabled,!cell.isHiddenOrHasHiddenAncestor,
              let hit=WindowOverlay.hit(in:window,at:windowPoint),
              hit === cell || hit.isDescendant(of:cell) else { return nil }
        return tabs[index]
    }
    func rectForTab(_ id:UUID) -> NSRect? {
        guard let index=tabs.firstIndex(where: { $0.id == id }) else { return nil }; return convert(geometry.rects[index],to:nil)
    }
    private func layoutFor(_ index: Int) -> TabItemLayout {
        TabItemLayout(rect: geometry.rects[index], hasDot: dot(index) != nil, closable: tabs[index].closable,
                      collapsed: collapsed.contains(index), actionsCount: !collapsed.contains(index) || exposedActions.contains(tabs[index].id) ? actions(index).count : 0)
    }
    #if DEBUG
    var devState: String {
        let g = geometry
        let data: [String: Any] = ["mode": displayMode.rawValue, "offset": g.offset, "maximumOffset": g.maximumOffset,
            "titleMeasurements":titleMeasurementCount,"frameAnimations":frameAnimationCount,"cellConfigurations":cellConfigurationCount,
            "plus": NSStringFromRect(g.plus), "viewport": NSStringFromRect(g.viewport), "overflow": g.overflow != nil,
            "tabs": tabs.enumerated().map { index, tab -> [String: Any] in
                let item = layoutFor(index)
                return ["id":tab.id.uuidString,"index":index,"rect":NSStringFromRect(g.rects[index]),"visible":g.isFullyVisible(index),
                        "pinned":!tab.closable,"collapsed":collapsed.contains(index),"title":tab.title,"titleWidth":titleWidth(tab,selected: index == selected),
                        "iconRect":NSStringFromRect(item.icon),"titleRect":NSStringFromRect(item.title),"closeRect":item.close.map(NSStringFromRect) ?? "",
                        "dotRect":item.dot.map(NSStringFromRect) ?? "","selected":index==selected,"closeHovered":hoverIdx==index && hoverClose,
                        "actions":actions(index),"actionsVisible":cells[tab.id]?.actionsVisible ?? false,
                        "dotColor":dot(index).map { String(format:"#%02x%02x%02x",Int(($0.r*255).rounded()),Int(($0.g*255).rounded()),Int(($0.b*255).rounded())) } ?? ""]
            }]
        return (try? JSONSerialization.data(withJSONObject:data)).flatMap { String(data:$0,encoding:.utf8) } ?? "{}"
    }
    #endif
}

private final class TabClip: NSView {
    override init(frame:NSRect) { super.init(frame:frame); wantsLayer = true; layer?.masksToBounds = true }
    required init?(coder:NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
}

final class TabCell: FocusVisibleButton, TactileTarget, NSTextFieldDelegate, PointerHoverAppearance {
    // Commit layout immediately for hit testing. AppKit can discard implicit
    // frame animations when a button redraws after its bounds change.
    func transition(to target: NSRect, duration: TimeInterval, timing: CAMediaTimingFunction?) {
        guard let layer else { frame = target; return }
        let visible = layer.presentation() ?? layer
        let oldBounds = visible.bounds, oldPosition = visible.position
        frame = target
        func animate(_ key: String, from: NSValue, to: NSValue) {
            guard from != to else { layer.removeAnimation(forKey: key); return }
            let animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = timing
            animation.fromValue = from
            animation.toValue = to
            layer.add(animation, forKey: key)
        }
        animate("bounds", from: NSValue(rect: oldBounds), to: NSValue(rect: layer.bounds))
        animate("position", from: NSValue(point: oldPosition), to: NSValue(point: layer.position))
    }

    private struct Configuration:Equatable {
        let model:ObjectIdentifier, title:String, icon:String
        let selected:Bool, collapsed:Bool, terminal:Bool, closable:Bool, shared:Bool, watching:Bool, leafShared:Bool
        let dot:Theme.RGBA?, actions:[String]
    }
    private var configuration:Configuration?
    private(set) var renameField: NSTextField?
    var tactileStyle:TactileStyle { .navigation }
    private weak var strip: TabStrip?
    private var tab: TermTab
    private var selected = false, collapsed = false, terminal = false, hovering = false
    private var color: Theme.RGBA?
    private var actionNames: [String] = []
    private var actionButtons: [SessionTabButton] = []
    private var cachedActionButtons:[String:SessionTabButton] = [:]
    private(set) var isMergeTarget = false
    // The reference's .tab.term.active is more specific than .tab.tab-merge-hover
    // for box-shadow (unlike its !important background and text declarations).
    private var showsMergeShadow:Bool { isMergeTarget && !(selected && terminal) }
    private lazy var mergeInsetMotion = ControlColorMotion(in:self,duration:0.18)
    var displayedMergeInset:NSColor { mergeInsetMotion.colors.first ?? Theme.blue.withAlpha(0).color }
    var displayedMergeInsetPresentation:(color:NSColor,spread:CGFloat,rect:NSRect,radius:CGFloat) {
        // CSS interpolates the shadow's spread and opaque blue alpha together.
        // Keep its outer edge at the padding edge throughout the180ms motion.
        let color = displayedMergeInset,spread = 1.5*color.alphaComponent,inset = 1+spread/2
        let rect = NSRect(x:bounds.minX+inset,y:bounds.minY+inset,
                          width:max(0,bounds.width-2*inset),height:max(0,bounds.height-2*inset))
        return (color,spread,rect,max(0,8-inset))
    }
    private lazy var colorMotion = ControlColorMotion(in:self)
    private var restingBackground: NSColor {
        if isMergeTarget {
            let a = Theme.blue,b = Theme.titlebarTab
            return Theme.RGBA(r:a.r*0.24+b.r*0.76,g:a.g*0.24+b.g*0.76,b:a.b*0.24+b.b*0.76).color
        }
        return selected ? (terminal ? Theme.tabTermBg.color : Theme.titlebarTab.color)
            : hovering ? (Theme.appThemeID == nil ? Theme.RGBA(0xffffff,0.06) : Theme.c("titlebarHover")).color : .clear
    }
    private var restingForeground: NSColor {
        isMergeTarget ? Theme.c("titlebarTabText").color : selected ? (terminal ? Theme.tabTermFg.color : (Theme.appThemeID == nil ? Theme.titlebarText : Theme.c("titlebarTabText")).color) : Theme.titlebarText.color
    }
    private var restingBorder: NSColor {
        selected ? (terminal ? Theme.tabTermLine.color : (Theme.appThemeID == nil ? Theme.RGBA(0xffffff,0.08) : Theme.c("titlebarTabBorder")).color) : .clear
    }
    var displayedColors: [NSColor] {
        colorMotion.colors.isEmpty ? [restingBackground,restingForeground,restingBorder] : colorMotion.colors
    }
    private func restyle(animated: Bool) {
        colorMotion.set([restingBackground,restingForeground,restingBorder],animated:animated,
                        interpolationSpaces:[isMergeTarget ? .oklab : .sRGB,.sRGB,.sRGB])
        mergeInsetMotion.set([Theme.blue.withAlpha(showsMergeShadow ? 1 : 0).color],animated:animated)
        updateShadow(animated:animated)
        needsDisplay = true
    }
    func setMergeTarget(_ value:Bool,animated:Bool) {
        guard isMergeTarget != value else { return }
        isMergeTarget = value;restyle(animated:animated)
    }
    private var shadowSignature:[CGFloat] = []
    private var shadowWasMergeTarget = false
    private func updateShadow(animated:Bool) {
        let next:NSShadow?
        if showsMergeShadow {
            let glow = NSShadow();glow.shadowColor = Theme.c("accent-glow").color
            glow.shadowBlurRadius = 6;glow.shadowOffset = .zero;next = glow
        } else if selected, let skin = Theme.resolvedAppTheme {
            let selectedShadow = NSShadow()
            selectedShadow.shadowColor = skin.color("titlebar-tab-shadow-color").color
            selectedShadow.shadowBlurRadius = skin.isDark ? 2 : 1.5
            selectedShadow.shadowOffset = NSSize(width:0,height:1)
            next = selectedShadow
        } else { next = nil }
        guard let layer else { return }
        let c = (next?.shadowColor ?? NSColor.clear).usingColorSpace(.sRGB) ?? .clear
        let radius = next?.shadowBlurRadius ?? 0,offset = next?.shadowOffset ?? .zero
        let signature = [c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent,radius,offset.width,offset.height]
        guard signature != shadowSignature || !animated else { return }
        let mergeChange = isMergeTarget || shadowWasMergeTarget;shadowWasMergeTarget = isMergeTarget
        let prior = layer.presentation() ?? layer
        let oldColor = prior.shadowColor,oldOpacity = prior.shadowOpacity,oldRadius = prior.shadowRadius,oldOffset = prior.shadowOffset
        shadowSignature = signature
        CATransaction.begin();CATransaction.setDisableActions(true)
        shadow = next
        layer.shadowColor = c.withAlphaComponent(1).cgColor;layer.shadowOpacity = Float(c.alphaComponent)
        layer.shadowRadius = radius;layer.shadowOffset = offset
        updateShadowPath()
        CATransaction.commit()
        layer.removeAnimation(forKey:"tab-merge-shadow")
        if animated,mergeChange,window?.isVisible == true,!isHiddenOrHasHiddenAncestor,!ViewEntrance.reduceMotion {
            // CSS pads a missing shadow with a transparent version of the
            // visible color. With opacity separate from RGB, fading through
            // opaque black would darken the hue a second time in mid-transition.
            let fromColor = oldOpacity > 0 ? (oldColor ?? layer.shadowColor) : layer.shadowColor
            let toColor = layer.shadowOpacity > 0 ? layer.shadowColor : fromColor
            let group = CAAnimationGroup()
            group.animations = [("shadowColor",fromColor as Any?,toColor as Any?),
                ("shadowOpacity",oldOpacity,layer.shadowOpacity),("shadowRadius",oldRadius,layer.shadowRadius),
                ("shadowOffset",NSValue(size:oldOffset),NSValue(size:layer.shadowOffset))].map { path,from,to in
                    let a = CABasicAnimation(keyPath:path);a.fromValue = from;a.toValue = to;a.duration = 0.18;return a
                }
            group.duration = 0.18;group.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(group,to:layer,key:"tab-merge-shadow",owner:self)
        }
    }
    private func updateShadowPath() {
        // CSS casts from the border box even as its paint becomes transparent.
        // Keep that silhouette during fade-out; opacity alone controls visibility.
        let rect = bounds.insetBy(dx:0.5,dy:0.5)
        layer?.shadowPath = rect.width > 0 && rect.height > 0
            ? CGPath(roundedRect:rect,cornerWidth:8,cornerHeight:8,transform:nil) : nil
    }
    private var pendingActionsHide: DispatchWorkItem?
    private(set) var sharingDot: SharingStatusDot?
    private(set) var actionsVisible = false
    var closeHovered = false { didSet { if closeHovered != oldValue { needsDisplay = true } } }
    override var isEnabled:Bool { didSet { if !isEnabled { strip?.cancelPointerTracking(for:self);TactileFeedback.forView(self)?.finish() };refreshActions() } }
    var titleFont: NSFont { TabStrip.fontForTitle(selected: selected) }
    override var isFlipped: Bool { true }
    init(tab: TermTab, strip: TabStrip) {
        self.tab = tab; self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true; isBordered = false; title = ""; target = self; action = #selector(activate)
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        setAccessibilityIdentifier("tab-" + tab.id.uuidString)
        addTrackingArea(NSTrackingArea(rect: .zero,options:[.mouseEnteredAndExited,.mouseMoved,.activeInKeyWindow,.inVisibleRect,.enabledDuringMouseDrag],owner:self,userInfo:nil))
    }
    required init?(coder: NSCoder) { nil }
    @objc private func activate() { strip?.select(tab.id) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
           [36,76,49].contains(event.keyCode), !event.isARepeat {
            performClick(nil)
        } else { super.keyDown(with:event) }
    }
    @discardableResult
    func configure(tab:TermTab,selected:Bool,collapsed:Bool,terminal:Bool,dot:Theme.RGBA?,actions:[String],title:String? = nil) -> Bool {
        let leaf = (tab as? WsTab)?.ws.focusedLeaf
        let next = Configuration(model:ObjectIdentifier(tab),title:title ?? tab.title,icon:tab.iconName ?? tab.wsIconName,
            selected:selected,collapsed:collapsed,terminal:terminal,closable:tab.closable,shared:tab.shareOn,
            watching:leaf?.watchOn == true,leafShared:leaf?.shareOn == true,dot:dot,actions:actions)
        guard configuration != next else { return false }
        configuration = next
        if self.tab !== tab || !tab.closable { strip?.cancelPointerTracking(for:self) }
        else if collapsed { strip?.cancelClose(for:self,preservingMiddle:true) }
        self.tab = tab
        self.selected = selected; self.collapsed = collapsed; self.terminal = terminal; color = dot
        setAccessibilityLabel(next.title); toolTip = next.title
        if actionNames != actions {
            for (name,button) in zip(actionNames,actionButtons) {
                button.allowsInteraction = false
                ViewEntrance.cancel(in:button); button.removeFromSuperview(); cachedActionButtons[name] = button
            }
            actionButtons = []; actionNames = actions
            for name in actions {
                if let cached = cachedActionButtons.removeValue(forKey:name) {
                    addSubview(cached); actionButtons.append(cached); continue
                }
                let label = name == "split-right" ? L("向右分屏") : name == "split-down" ? L("向下分屏") : name == "sftp-reset" ? L("重置 SFTP") : name == "watch" ? L("会话监控") : name == "share" ? L("共享 Console") : L("重新连接")
                let button = SessionTabButton(icon: name == "split-right" ? "cols" : name == "split-down" ? "rows" : name == "watch" ? "eye" : name == "share" ? "broadcast" : "refresh", label: label)
                button.setAccessibilityIdentifier("tab-"+name+"-"+tab.id.uuidString)
                if name == "sftp-reset" { button.toolTip = L("重置 SFTP：双栏回到选择主机") }
                button.fire = { [weak self] in guard let self else { return }; self.strip?.perform(name,for:self.tab.id) }
                addSubview(button); actionButtons.append(button)
            }
        }
        for (name, button) in zip(actionNames,actionButtons) {
            button.on = name == "watch" && next.watching
            button.shared = name == "share" && next.leafShared
            button.allowsInteraction = actionsVisible
            if pendingActionsHide == nil { button.isHidden = !actionsVisible }
        }
        if tab.shareOn && dot != nil && !collapsed {
            if sharingDot == nil { let dot = SharingStatusDot(); sharingDot = dot; addSubview(dot) }
            sharingDot?.pulsing = true
        } else { sharingDot?.removeFromSuperview(); sharingDot = nil }
        refreshActions(); restyle(animated:true); needsLayout = true
        return true
    }
    func refreshActions() {
        let focus = window?.firstResponder as? NSView
        let visible = isEnabled && !isHiddenOrHasHiddenAncestor && renameField == nil && (hovering || focus === self || focus?.isDescendant(of:self) == true)
        guard visible != actionsVisible else { return }
        actionsVisible = visible
        pendingActionsHide?.cancel(); pendingActionsHide = nil
        strip?.actionsChanged(tab.id,visible:visible)
        let animate = window?.isVisible == true && !ViewEntrance.reduceMotion
        for button in actionButtons {
            button.allowsInteraction = visible
            if visible { button.isHidden = false }
            if let layer = button.layer {
                let start = layer.presentation()?.opacity ?? layer.opacity
                button.alphaValue = visible ? 1 : 0
                let opacity = CABasicAnimation(keyPath:"opacity")
                opacity.fromValue = start; opacity.toValue = visible ? 1 : 0; opacity.duration = 0.18
                opacity.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                let motion = CABasicAnimation(keyPath:"transform")
                let hidden = CATransform3DScale(CATransform3DMakeTranslation(0,3,0),0.96,0.96,1)
                motion.fromValue = layer.presentation()?.transform ?? (visible ? hidden : CATransform3DIdentity)
                motion.toValue = visible ? CATransform3DIdentity : hidden
                motion.duration = 0.18; motion.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
                if animate {
                    ViewEntrance.add(opacity,to:layer,key:"harbor-actions-opacity")
                    ViewEntrance.add(motion,to:layer,key:"harbor-actions")
                } else {
                    layer.removeAnimation(forKey:"harbor-actions-opacity"); layer.removeAnimation(forKey:"harbor-actions")
                }
            }
        }
        if !visible {
            if animate {
                let hide = DispatchWorkItem { [weak self] in
                    guard let self, !self.actionsVisible else { return }
                    self.actionButtons.forEach { $0.isHidden = true }; self.pendingActionsHide = nil
                }
                pendingActionsHide = hide; DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:hide)
            } else { actionButtons.forEach { $0.isHidden = true } }
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let item = TabItemLayout(rect:bounds,hasDot:color != nil,closable:tab.closable,collapsed:collapsed,actionsCount:!collapsed || actionsVisible ? actionButtons.count : 0)
        updateShadowPath()
        for (index,button) in actionButtons.enumerated() {
            button.frame = item.actions.indices.contains(index) ? item.actions[index] : .zero
            button.alphaValue = actionsVisible ? 1 : 0
        }
        sharingDot?.frame = item.dot ?? .zero
        sharingDot?.isHidden = renameField != nil
        renameField?.frame = NSRect(x:30,y:(bounds.height-22)/2,width:136,height:22)
    }
    override func becomeFirstResponder() -> Bool { let accepted = super.becomeFirstResponder(); refreshActions(); return accepted }
    override func mouseEntered(with event: NSEvent) {
        guard isEnabled,!isHiddenOrHasHiddenAncestor,event.window == nil || event.window === window else { return }
        TactileFeedback.pointerEntered(self)
        updatePointerHover(true,animated:true); mouseMoved(with:event)
    }
    override func mouseExited(with event: NSEvent) { TactileFeedback.pointerExited(self);updatePointerHover(false,animated:true) }
    func updatePointerHover(_ hovered: Bool, animated: Bool) {
        let hovered = hovered && isEnabled && !isHiddenOrHasHiddenAncestor
        guard hovering != hovered || (!animated && colorMotion.isAnimating) || (!hovered && closeHovered) else { return }
        hovering = hovered
        if !hovered { closeHovered = false }
        refreshActions(); restyle(animated:animated)
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();if window == nil { strip?.cancelPointerTracking(for:self);ViewEntrance.cancel(in:self) };TactileFeedback.forView(self)?.finish();restyle(animated:false) }
    override func viewDidHide() { super.viewDidHide();strip?.cancelPointerTracking(for:self);ViewEntrance.cancel(in:self);TactileFeedback.forView(self)?.finish() }
    override func mouseMoved(with event:NSEvent) {
        let item = TabItemLayout(rect:bounds,hasDot:color != nil,closable:tab.closable,collapsed:collapsed,actionsCount:actionButtons.count)
        closeHovered = item.close?.contains(convert(event.locationInWindow,from:nil)) == true
    }
    override func mouseDown(with event: NSEvent) {
        guard renameField == nil else { return }
        let point = convert(event.locationInWindow,from:nil)
        let item = TabItemLayout(rect:bounds,hasDot:color != nil,closable:tab.closable,collapsed:collapsed,actionsCount:actionButtons.count)
        if item.close?.contains(point) == true { strip?.beginClose(self,tab:tab,event:event) }
        else { strip?.beginDrag(self,tab:tab,event:event) }
    }
    override func mouseDragged(with event: NSEvent) { strip?.mouseDragged(with:event) }
    override func mouseUp(with event: NSEvent) { strip?.endPress(from:self,event:event) }
    override func otherMouseDown(with event:NSEvent) {
        guard event.buttonNumber == 2,renameField == nil else { super.otherMouseDown(with:event);return }
        strip?.beginClose(self,tab:tab,event:event)
    }
    override func otherMouseUp(with event:NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseUp(with:event);return }
        strip?.endPress(from:self,event:event)
    }
    override func rightMouseDown(with event: NSEvent) { strip?.showContext(for:tab,cell:self,event:event) }
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let field = renameField, let parent = superview {
            let local = convert(point,from:parent)
            if field.frame.contains(local) { return field.hitTest(local) }
        }
        return super.hitTest(point)
    }
    func beginRename() {
        guard renameField == nil else { return }
        let field = TabRenameField(string:tab.title)
        field.font = .systemFont(ofSize:12.5); field.isBordered = false; field.focusRingType = .none
        field.hbText = "titlebarTabText"; field.backgroundColor = Theme.dyn("titlebar")
        field.wantsLayer = true; field.layer?.cornerRadius = 5; field.layer?.borderWidth = 1.5
        field.layer?.hbBorder = "tabTermIcon"; field.delegate = self
        field.setAccessibilityIdentifier("tab-rename-"+tab.id.uuidString); field.setAccessibilityLabel(L("重命名"))
        renameField = field; addSubview(field); refreshActions(); needsLayout = true; layoutSubtreeIfNeeded()
        field.selectText(nil)
        (window?.fieldEditor(false,for:field) as? NSTextView)?.insertionPointColor = Theme.blue.color
        needsDisplay = true
    }
    func finishRename(commit: Bool) {
        guard let field = renameField else { return }
        renameField = nil; field.delegate = nil
        if commit { _ = tab.rename(field.stringValue) }
        if window?.firstResponder === field.currentEditor() { window?.makeFirstResponder(self) }
        field.removeFromSuperview(); strip?.endRename(tab); refreshActions(); needsDisplay = true
    }
    func controlTextDidChange(_ obj: Notification) {
        guard let field = renameField, field.stringValue.count > 40 else { return }
        field.stringValue = String(field.stringValue.prefix(40))
    }
    func controlTextDidEndEditing(_ obj: Notification) { finishRename(commit:true) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { finishRename(commit:false); return true }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { finishRename(commit:true); return true }
        return false
    }
    override func draw(_ dirtyRect: NSRect) {
        let colors = displayedColors, bg = colors[0]
        bg.setFill(); let path = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:8,yRadius:8); path.fill()
        colors[2].setStroke(); path.lineWidth = 1; path.stroke()
        // CSS inset shadows begin at the padding edge, inside the existing1px
        // border. The0↔1.5px ring must not replace or expand the tab's border.
        let style = displayedMergeInsetPresentation
        if style.spread > 0,style.rect.width > 0,style.rect.height > 0 {
            style.color.setStroke()
            let inset = NSBezierPath(roundedRect:style.rect,xRadius:style.radius,yRadius:style.radius)
            inset.lineWidth = style.spread;inset.stroke()
        }
        let fg = colors[1]
        let item = TabItemLayout(rect:bounds,hasDot:color != nil,closable:tab.closable,collapsed:collapsed,actionsCount:actionButtons.count)
        let iconOpacity: CGFloat = Theme.appThemeID == nil ? 0.9 : selected ? 1 : 0.88
        hbIcon(configuration?.icon ?? tab.wsIconName,size:14,tint:(selected && terminal && Theme.appThemeID != nil ? Theme.c("tabTermIcon").color : fg).withAlphaComponent(iconOpacity)).draw(in:item.icon)
        if !collapsed && renameField == nil {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
            ((configuration?.title ?? tab.title) as NSString).draw(in:item.title,withAttributes:[.font:titleFont,.foregroundColor:fg,.paragraphStyle:paragraph])
            if let rect = item.close {
                if closeHovered {
                    (Theme.appThemeID == nil ? NSColor.white.withAlphaComponent(0.12) : Theme.c("titlebarHoverStrong").color).setFill()
                    NSBezierPath(roundedRect:rect,xRadius:4,yRadius:4).fill()
                }
                hbIcon("x",size:13,tint:fg.withAlphaComponent(closeHovered ? 1 : 0.52)).draw(in:rect.insetBy(dx:2,dy:2))
            }
            if !tab.shareOn, let color, let dot = item.dot {
                NSGraphicsContext.saveGraphicsState()
                let glow = NSShadow(); glow.shadowColor = color.color; glow.shadowBlurRadius = 3; glow.shadowOffset = .zero; glow.set()
                color.color.setFill(); NSBezierPath(ovalIn:dot).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
}

private final class SessionTabButton: FocusVisibleButton, TactileTarget {
    var tactileStyle:TactileStyle { .tabAction }
    var fire: (() -> Void)?
    var on = false { didSet { restyle(animated:true) } }
    var shared = false { didSet { restyle(animated:true) } }
    private let glyph: String
    private let resetGlyph = CALayer()
    private lazy var colorMotion = ControlColorMotion(in:self)
    var allowsInteraction = false { didSet { isEnabled = allowsInteraction } }
    override func hitTest(_ point:NSPoint) -> NSView? { allowsInteraction ? super.hitTest(point) : nil }
    override var acceptsFirstResponder: Bool { allowsInteraction && super.acceptsFirstResponder }
    private var hovering = false
    init(icon: String, label: String) {
        glyph = icon; super.init(frame:.zero)
        title = ""; isBordered = false; wantsLayer = true; target = self; action = #selector(activate)
        resetGlyph.anchorPoint = NSPoint(x: 0.5, y: 0.5)
        resetGlyph.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        resetGlyph.isHidden = true; layer?.addSublayer(resetGlyph)
        toolTip = label; setAccessibilityLabel(label)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
    }
    required init?(coder: NSCoder) { nil }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
           [36,76,49].contains(event.keyCode) { performClick(nil) }
        else { super.keyDown(with: event) }
    }
    @objc private func activate() {
        guard allowsInteraction else { return }
        fire?()
        if accessibilityIdentifier().hasPrefix("tab-sftp-reset-"), !ViewEntrance.reduceMotion {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0; spin.toValue = -2 * Double.pi; spin.duration = 0.45
            spin.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            ViewEntrance.add(spin, to: resetGlyph, key: "sftp-reset-spin")
        }
    }
    override func layout() {
        super.layout()
        resetGlyph.bounds = NSRect(x: 0, y: 0, width: 14, height: 14)
        resetGlyph.position = NSPoint(x: bounds.midX, y: bounds.midY)
        resetGlyph.contentsScale = window?.backingScaleFactor ?? 1
    }
    override func mouseEntered(with event:NSEvent) { hovering = true; restyle(animated:true) }
    override func mouseExited(with event:NSEvent) { hovering = false; restyle(animated:true) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovering = false;restyle(animated:false) }
    }
    private func restyle(animated:Bool) {
        let skin=Theme.resolvedAppTheme
        let background = shared ? (skin?.color("bar-share-bg").color ?? Theme.RGBA(0x1d4d7d,0.55).color)
            : on ? (skin?.color("bar-ok-bg").color ?? Theme.RGBA(0x1f5c33,0.55).color)
            : hovering ? (skin?.color("titlebarHoverStrong").color ?? NSColor.white.withAlphaComponent(0.1)) : .clear
        let base = accessibilityIdentifier().hasPrefix("tab-sftp-reset-") ? Theme.titlebarText : Theme.tabTermFg
        let color = shared ? (skin?.color("bar-share-fg").color ?? Theme.RGBA(0x6cb8ff).color)
            : on ? (skin?.color("bar-ok-fg").color ?? Theme.RGBA(0x7fe0a3).color) : base.color.withAlphaComponent(hovering ? 1 : 0.74)
        colorMotion.set([background,color],animated:animated); needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        let colors = colorMotion.colors
        guard colors.count == 2 else { return }
        colors[0].setFill(); NSBezierPath(roundedRect:bounds,xRadius:5,yRadius:5).fill()
        let image = hbIcon(glyph,size:14,tint:colors[1])
        if accessibilityIdentifier().hasPrefix("tab-sftp-reset-") {
            resetGlyph.isHidden = false
            resetGlyph.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else { image.draw(in:bounds.insetBy(dx:5,dy:5)) }
    }
}

private final class TabRenameCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds:rect.insetBy(dx:6,dy:0)) }
}
private final class TabRenameField: NSTextField {
    override class var cellClass: AnyClass? { get { TabRenameCell.self } set {} }
    override func layout() {
        super.layout()
        layer?.shadowColor = Theme.c("accent-ring").color.cgColor; layer?.shadowOpacity = 1
        layer?.shadowOffset = .zero; layer?.shadowRadius = 0
        layer?.shadowPath = CGPath(roundedRect:bounds.insetBy(dx:-2,dy:-2),cornerWidth:7,cornerHeight:7,transform:nil)
        layer?.masksToBounds = false
    }
}
