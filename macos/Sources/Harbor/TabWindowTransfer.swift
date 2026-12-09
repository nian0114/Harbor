import AppKit
import HarborKit

/// Prepare the ownership handoff before either window changes its view tree.
/// The original tab, Workspace, terminal and Session objects move together.
enum TabWindowTransfer {
    struct Plan {
        let source:[TermTab], destination:[TermTab]
        let sourceSelection:Int, destinationSelection:Int
    }
    static func prepare(_ tab:TermTab,source:[TermTab],selected:Int,destination:[TermTab],at insertion:Int) -> Plan? {
        guard tab.closable,let index = source.firstIndex(where: { $0 === tab }),
              source.filter({ $0.id == tab.id }).count == 1,
              !destination.contains(where: { $0.id == tab.id }) else { return nil }
        let active = source.indices.contains(selected) ? source[selected] : nil
        var remaining = source; remaining.remove(at:index)
        let next:Int
        if let active,active !== tab,let index = remaining.firstIndex(where: { $0 === active }) { next = index }
        else {
            let kinds:[TabCloseFocus.Kind] = remaining.map { $0.closable ? ($0 is NewTab ? .other : .session) : ($0 is SFTPTab ? .sftp : .vault) }
            next = TabCloseFocus.next(in:kinds,closedIndex:index,closedKind:tab is NewTab ? .other : .session) ?? 0
        }
        let pinned = destination.prefix { !$0.closable }.count
        let target = min(destination.count,max(pinned,insertion))
        var receiving = destination; receiving.insert(tab,at:target)
        return Plan(source:remaining,destination:receiving,sourceSelection:next,destinationSelection:target)
    }
}
