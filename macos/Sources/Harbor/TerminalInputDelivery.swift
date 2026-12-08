import Foundation
import CHarbor
import HarborKit

/// Capture before opening variables/confirmation. Keep the original Session
/// objects alive and reject the entire operation if any destination changed.
final class TerminalInputDelivery {
    let scope: TerminalInputScope
    private let panes: [(UUID, Session)]
    private let isCurrent: () -> Bool
    private var consumed = false

    static func capture(for leaf: TermTab, isCurrent: @escaping () -> Bool = { true }) -> TerminalInputDelivery? {
        guard let session = leaf.session else { return nil }
        let revision = leaf.sessionRevision
        return TerminalInputDelivery(panes: [(leaf.wsLeafId, session)]) { [weak leaf] in
            leaf?.session === session && leaf?.sessionRevision == revision && isCurrent()
        }
    }

    init?(panes: [(UUID, Session)], isCurrent: @escaping () -> Bool) {
        guard let scope = TerminalInputScope(panes.map { $0.1.inputContext(pane: $0.0) }) else { return nil }
        self.scope = scope; self.panes = panes; self.isCurrent = isCurrent
    }
    var valid: Bool {
        !consumed && isCurrent() && scope.matches(panes.map { $0.1.inputContext(pane: $0.0) })
    }
    @discardableResult
    func deliver(_ text: String, run: Bool) -> Bool {
        guard valid else { return false }
        consumed = true
        for (_, session) in panes {
            text.withCString { hb_session_paste(session.sess, $0) }
            if run { hb_session_key(session.sess, hb_key(rawValue: 1), 0) }
        }
        return true
    }
}
