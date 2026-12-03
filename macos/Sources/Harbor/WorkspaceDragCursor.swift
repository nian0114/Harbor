import AppKit

/// Cursor-rect tracking would otherwise replace the drag hand when crossing
/// terminal text or buttons. Scope the override to its originating window;
/// native mouse capture keeps selection events with the drag source.
final class WorkspaceDragCursor {
    private weak var window:NSWindow?
    private let cursor:NSCursor
    private var ownsCursorRects = false,cursorPushed = false
    var isActive:Bool { window != nil }
    init(cursor:NSCursor = .closedHand) { self.cursor = cursor }
    func begin(in window:NSWindow) {
        guard window.isVisible,!window.isMiniaturized else { clear();return }
        guard self.window !== window else { update();return }
        clear();self.window = window
        ownsCursorRects = window.areCursorRectsEnabled
        if ownsCursorRects { window.disableCursorRects() }
        update()
    }
    func update() {
        guard let window,window.isVisible,!window.isMiniaturized else { clear();return }
        if !cursorPushed { cursor.push();cursorPushed = true }
        cursor.set()
    }
    func clear() {
        let previous = window,restoreRects = ownsCursorRects
        window = nil;ownsCursorRects = false
        if cursorPushed { cursorPushed = false;cursor.pop() }
        if restoreRects { previous?.enableCursorRects() }
    }
    deinit { clear() }
}
