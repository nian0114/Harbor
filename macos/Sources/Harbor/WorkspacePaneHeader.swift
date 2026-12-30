import AppKit
import HarborKit

/// Preserve space for hidden actions, collapse absent pills, and truncate only
/// the title. Manual child frames also avoid contradictory constraints in tiny
/// nested panes: fixed controls may be clipped by the pane, never squeezed.
final class WorkspacePaneHeader: NSView, NSViewToolTipOwner, NSTextFieldDelegate {
    var onRename: ((String) -> Void)?
    private var editor: NSTextField?
    static let height:CGFloat = 31.5 // Native1.5pt border + CSS30pt header.
    var onFocus: (() -> Void)?
    var onSelect: (() -> Void)?
    var onDrag: ((NSEvent,Bool) -> Void)?
    var onDragBegin: (() -> Void)?
    var onDragCancelled: (() -> Void)?
    /// The Workspace owns the current leaf/header identity and event window.
    /// Standalone presentation tests may supply their own gesture callbacks.
    var permitsPointerTracking: ((NSEvent) -> Bool)?
    private let titleHost = NSView(), spacer = NSView()
    private weak var glyph:NSImageView?, text:WorkspaceChromeLabel?, pill:WorkspaceBroadcastPill?, badge:NSTextField?, actions:NSStackView?
    private let actionBackdrop = CAGradientLayer()
    func applyActionBackground(_ color:NSColor) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        actionBackdrop.colors = [color.withAlphaComponent(0).cgColor,color.cgColor]
        CATransaction.commit()
    }
    private var gesture = WorkspacePaneDragGesture()
    private var pointerPressed = false
    var dragToolTipTag:NSView.ToolTipTag? { dragHintOwner.tag }
    private lazy var dragHintOwner:ScopedToolTip = {
        let hint = ScopedToolTip(in:self)
        hint.textAt = { [weak self] _ in self?.dragHint }
        hint.enabled = { [weak self] in self?.pointerPressed == false && self?.editor == nil }
        return hint
    }()
    private var cursorPushed = false
    private let pressCursor:NSCursor
    private var windowObservers:[NSObjectProtocol] = []
    init(frame:NSRect = .zero,cursor:NSCursor = .closedHand) {
        pressCursor = cursor;super.init(frame:frame)
    }
    required init?(coder:NSCoder) { nil }
    deinit {
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        releasePressCursor()
    }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var isHidden: Bool { didSet { if isHidden { clearTracking() }; updateDragHint() } }
    var dragHint:String { L("拖动标题栏可调整分屏位置，拖到顶部标签栏可移出为独立 Tab") }

    private func clearDragHint() { dragHintOwner.remove() }
    private func updateDragHint() { dragHintOwner.update() }
    override func updateTrackingAreas() { super.updateTrackingAreas();updateDragHint() }
    func view(_ view:NSView,stringForToolTip tag:NSView.ToolTipTag,point:NSPoint,userData:UnsafeMutableRawPointer?) -> String {
        dragHintOwner.view(view,stringForToolTip:tag,point:point,userData:userData)
    }
    private var rowHeight:CGFloat {
        let actionHeight=actions?.arrangedSubviews.filter { !$0.isHidden }.map { $0.intrinsicContentSize.height }.max() ?? 0
        let pillHeight=pill?.isHidden == false ? pill?.intrinsicContentSize.height ?? 0 : 0
        let badgeHeight=badge?.stringValue.isEmpty == false ? badge?.intrinsicContentSize.height ?? 0 : 0
        // The fixed Chinese picker title has a17pt CSS line box even with no
        // actions. CoreText's glyph bounds alone omit that normal line leading.
        return max(17,text?.intrinsicContentSize.height ?? 0,actionHeight,pillHeight,badgeHeight)
    }
    var preferredHeight:CGFloat { (superview?.layer?.borderWidth ?? 1.5)+10+rowHeight }

    func install(icon:NSImageView,title:WorkspaceChromeLabel,pill:WorkspaceBroadcastPill,badge:NSTextField,actions:NSStackView) {
        glyph = icon; text = title; self.pill = pill; self.badge = badge; self.actions = actions
        titleHost.wantsLayer = true; titleHost.layer?.masksToBounds = true
        [icon,title].forEach { $0.translatesAutoresizingMaskIntoConstraints = true; titleHost.addSubview($0) }
        // Give the native stack its real size before an autoresizing-mask
        // constraint can temporarily lock it to0×0 during initial mounting.
        let visible = actions.arrangedSubviews.filter { !$0.isHidden }
        let width = visible.reduce(CGFloat(0)) { $0+$1.intrinsicContentSize.width }+CGFloat(max(0,visible.count-1))*actions.spacing
        actions.frame = CGRect(x:0,y:0,width:width,height:20)
        [titleHost,pill,badge,spacer,actions].forEach { $0.translatesAutoresizingMaskIntoConstraints = true; addSubview($0) }
        // The stack owns fixed-size button constraints. Its own geometry is
        // assigned here; do not generate competing autoresizing constraints.
        actions.translatesAutoresizingMaskIntoConstraints = false
        // Keep the fade on the animated group, outside the button hit rectangles.
        actions.wantsLayer = true; actions.layer?.masksToBounds = false
        actionBackdrop.name = "pane-action-backdrop"
        actionBackdrop.startPoint = CGPoint(x:0,y:0.5); actionBackdrop.endPoint = CGPoint(x:1,y:0.5)
        actionBackdrop.locations = [0,0.28]; actionBackdrop.zPosition = -1
        actions.layer?.insertSublayer(actionBackdrop,at:0)
        spacer.setAccessibilityElement(false)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        defer { updateDragHint() }
        guard bounds.height>0,let glyph,let text,let pill,let badge,let actions else { return }
        let border = superview?.layer?.borderWidth ?? 1.5
        let row = CGRect(x:border+12,y:border+8,width:max(0,bounds.width-2*border-24),height:rowHeight)
        editor?.frame = CGRect(x:row.minX,y:row.midY-11,width:row.width,height:22)
        let visible = actions.arrangedSubviews.filter { !$0.isHidden }
        let actionWidth = visible.reduce(CGFloat(0)) { $0+$1.intrinsicContentSize.width }+CGFloat(max(0,visible.count-1))*actions.spacing
        let pillWidth = pill.isHidden ? 0 : pill.intrinsicContentSize.width
        let badgeWidth = badge.stringValue.isEmpty ? 0 : badge.intrinsicContentSize.width
        let gaps = CGFloat(2+(pill.isHidden ? 0 : 1)+(badgeWidth>0 ? 1 : 0))*8
        let titleWidth = min(19+text.naturalWidth,max(0,row.width-actionWidth-pillWidth-badgeWidth-gaps))
        let titleHeight = max(13,text.intrinsicContentSize.height)
        titleHost.frame = CGRect(x:row.minX,y:row.midY-titleHeight/2,width:titleWidth,height:titleHeight)
        glyph.frame = CGRect(x:0,y:(titleHeight-13)/2,width:13,height:13)
        text.frame = CGRect(x:19,y:(titleHeight-text.intrinsicContentSize.height)/2,width:max(0,titleWidth-19),height:text.intrinsicContentSize.height)
        var x = titleHost.frame.maxX
        if !pill.isHidden {
            x+=8; pill.frame = CGRect(x:x,y:row.midY-pill.intrinsicContentSize.height/2,width:pillWidth,height:pill.intrinsicContentSize.height); x+=pillWidth
        }
        if badgeWidth>0 {
            x+=8; badge.frame = CGRect(x:x,y:row.midY-badge.intrinsicContentSize.height/2,width:badgeWidth,height:badge.intrinsicContentSize.height);x+=badgeWidth
        } else { badge.frame = .zero }
        let actionX = max(x+16,row.maxX-actionWidth)
        spacer.frame = CGRect(x:x+8,y:row.midY,width:max(0,actionX-x-16),height:0)
        let actionHeight=visible.map { $0.intrinsicContentSize.height }.max() ?? 0
        actions.frame = CGRect(x:actionX,y:row.midY-actionHeight/2,width:actionWidth,height:actionHeight)
        let leading = min(18,actionX-x)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        actionBackdrop.frame = visible.isEmpty ? .zero : CGRect(x:-leading,y:-2,width:leading+actionWidth+4,height:actionHeight+4)
        CATransaction.commit()
    }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds,cursor:.openHand) }
    private func releasePressCursor() {
        if cursorPushed { cursorPushed = false;pressCursor.pop() }
    }
    private func clearTracking() {
        let active = gesture.isDragging
        gesture.cancel()
        pointerPressed = false
        releasePressCursor()
        if active { onDragCancelled?() }
        updateDragHint()
    }
    func cancelDragTracking() { clearTracking() }
    override func menu(for event:NSEvent) -> NSMenu? {
        guard onRename != nil, editor == nil else { return nil }
        let menu = NSMenu()
        let item = menu.addItem(withTitle:L("重命名"),action:#selector(beginRename),keyEquivalent:"")
        item.target = self
        return menu
    }
    @objc func beginRename() {
        guard let window, let text, onRename != nil, editor == nil, !isHiddenOrHasHiddenAncestor else { return }
        clearTracking()
        onSelect?()
        let field = NSTextField(string:text.stringValue)
        field.font = text.font
        field.usesSingleLineMode = true
        field.delegate = self
        field.setAccessibilityLabel(L("重命名"))
        field.setAccessibilityIdentifier("pane-rename")
        editor = field
        addSubview(field)
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard window.makeFirstResponder(field) else { finishRename(commit:false); return }
        field.currentEditor()?.selectAll(nil)
    }
    private func finishRename(commit:Bool, restoreFocus:Bool = false) {
        guard let field = editor else { return }
        editor = nil
        field.delegate = nil
        let draft = field.currentEditor()?.string ?? field.stringValue
        field.removeFromSuperview()
        if commit, draft != text?.stringValue { onRename?(draft) }
        if restoreFocus { onSelect?() }
        updateDragHint()
    }
    func controlTextDidEndEditing(_ obj:Notification) { finishRename(commit:true) }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): finishRename(commit:true,restoreFocus:true)
        case #selector(NSResponder.cancelOperation(_:)): finishRename(commit:false,restoreFocus:true)
        default: return false
        }
        return true
    }
    override func mouseDown(with event:NSEvent) {
        clearTracking()
        guard event.type == .leftMouseDown,permitsPointerTracking?(event) != false else { return }
        if event.clickCount == 2, onRename != nil { beginRename(); return }
        gesture.begin(at:event.locationInWindow)
        pointerPressed = true;clearDragHint()
        if window?.isVisible == true { pressCursor.push();cursorPushed = true }
        onSelect?()
    }
    override func mouseDragged(with event:NSEvent) {
        guard event.type == .leftMouseDragged,permitsPointerTracking?(event) != false else { clearTracking();return }
        let wasActive = gesture.isDragging
        if gesture.move(to:event.locationInWindow) {
            if !wasActive {
                // Hand off the pressed-header cursor before the window-wide
                // drag cursor pushes its own entry onto the native stack.
                releasePressCursor();onDragBegin?()
            }
            guard gesture.isDragging else { return }
            onDrag?(event,false)
        }
    }
    override func mouseUp(with event:NSEvent) {
        guard event.type == .leftMouseUp,permitsPointerTracking?(event) != false else { clearTracking();return }
        let active = gesture.finish()
        defer { clearTracking() }
        if active { onDrag?(event,true) }
    }
    override func viewDidHide() { super.viewDidHide(); finishRename(commit:false);clearTracking();clearDragHint() }
    override func viewDidUnhide() { super.viewDidUnhide();updateDragHint() }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { clearTracking();clearDragHint() }
        super.viewWillMove(toSuperview:newSuperview)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow();clearTracking()
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) };windowObservers=[]
        guard let window else { return }
        // A press below8px has no MainWindow drag feedback yet. It still owns
        // a pending origin and cursor, so it needs the same cancellation edge.
        for name in [NSWindow.didResignKeyNotification,NSWindow.willCloseNotification,NSWindow.didMiniaturizeNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in self?.clearTracking() })
        }
    }
    override func hitTest(_ point:NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var candidate:NSView? = hit
        while let view = candidate,view !== self {
            if view is NSButton || view === editor { return hit };candidate = view.superview
        }
        return self
    }
    override var acceptsFirstResponder: Bool { !isHiddenOrHasHiddenAncestor }
    override func becomeFirstResponder() -> Bool { onFocus?();return true }
}
