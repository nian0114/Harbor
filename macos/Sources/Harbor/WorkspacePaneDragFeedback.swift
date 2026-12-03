import AppKit

/// Own transient pane presentation separately from the session/layout model.
/// Clearing first releases ownership so a header cancellation can reenter it.
final class WorkspacePaneDragFeedback {
    let ghost = WorkspaceDragGhost(frame:.zero)
    private weak var source:WorkspacePaneView?
    var isActive:Bool { source?.isDragSource == true }
    func begin(source:WorkspacePaneView) {
        guard self.source !== source || !isActive else { return }
        clear();self.source = source;source.setDragSource(true)
    }
    func clear() {
        let previous = source;source = nil
        ghost.removeFromSuperview()
        previous?.setDragSource(false)
        previous?.subviews.compactMap { $0 as? WorkspacePaneHeader }.first?.cancelDragTracking()
    }
    deinit { clear() }
}
