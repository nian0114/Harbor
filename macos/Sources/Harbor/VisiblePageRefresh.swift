import AppKit

/// Merge model notifications while visible; hidden/detached pages retain only
/// one invalidation, consumed when they return. User actions can still reload
/// synchronously when they require an immediate result.
final class VisiblePageRefresh {
    private let isVisible: () -> Bool
    private let refresh: () -> Void
    private var pending: DispatchWorkItem?
    private var dirty = false
    init(isVisible: @escaping () -> Bool, refresh: @escaping () -> Void) {
        self.isVisible = isVisible; self.refresh = refresh
    }
    convenience init(owner: NSView, refresh: @escaping () -> Void) {
        self.init(isVisible: { [weak owner] in
            owner?.window != nil && owner?.isHiddenOrHasHiddenAncestor == false
        }, refresh: refresh)
    }
    deinit { pending?.cancel() }
    func invalidate() { dirty = true; resume() }
    func suspend() { pending?.cancel(); pending = nil }
    /// Explicit navigation can settle presentation before mounting a window.
    func flush() {
        guard dirty else { return }
        suspend(); dirty = false
        PageSwitchTrace.measure("PageReload") { refresh() }
    }
    func resume() {
        guard dirty, pending == nil, isVisible() else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard self.dirty, self.isVisible() else { return }
            self.flush()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: work)
    }
}
