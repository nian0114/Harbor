/// The array describes the tabs after removal; closedIndex is the former slot.
/// Session navigation skips fixed pages and empty New Tabs before falling back
/// to Vault. Non-session pages use their immediate neighbours, excluding SFTP.
public enum TabCloseFocus {
    public enum Kind { case session, other, vault, sftp }
    public static func next(in tabs:[Kind], closedIndex:Int, closedKind:Kind) -> Int? {
        guard !tabs.isEmpty else { return nil }
        let slot=min(max(0,closedIndex),tabs.count)
        if closedKind == .session {
            if let right=tabs.indices.dropFirst(slot).first(where:{ tabs[$0] == .session }) { return right }
            if let left=tabs.indices.prefix(slot).reversed().first(where:{ tabs[$0] == .session }) { return left }
        } else {
            if slot<tabs.count, tabs[slot] != .sftp { return slot }
            if slot>0, tabs[slot-1] != .sftp { return slot-1 }
        }
        return tabs.firstIndex(of:.vault) ?? 0
    }
}
