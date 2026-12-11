import Foundation

/// A forest built only from exact owner instances in one session. Ownership
/// alone does not imply modality; only the peer's disabled style blocks input.
public struct RemoteAppWindowRelations {
    public struct Node {
        public let state: RemoteAppWindowState
        public let generation: UInt64
        public init(state: RemoteAppWindowState, generation: UInt64) { self.state = state; self.generation = generation }
    }
    public let parents: [UInt32: UInt32]
    public let visible, enabled, focusable, ownerAvailable: Set<UInt32>
    public let frontToBack, ownerFirst: [UInt32]
    private let nodes: [UInt32: Node]
    private let active: UInt32

    public init(nodes input: [UInt32: Node] = [:], order: [UInt32] = [], active: UInt32 = 0) {
        let nodes = input.count <= 256 ? input.filter { $0.key == $0.value.state.id && $0.value.generation > 0 } : [:]
        self.nodes = nodes; self.active = active
        var candidates: [UInt32: UInt32] = [:], stale: Set<UInt32> = []
        for (id,node) in nodes where node.state.owner != 0 && node.state.ownerInstanceGeneration != 0 {
            let owner = node.state.owner
            if nodes[owner]?.generation == node.state.ownerInstanceGeneration { candidates[id] = owner }
            else { stale.insert(id) }
        }
        // Discard every edge whose chain reaches a cycle. Never hand a cyclic
        // graph to AppKit or infer an application-wide modal relationship.
        var invalid: Set<UInt32> = []
        for id in candidates.keys {
            var path: Set<UInt32> = [], cursor = id
            while let parent = candidates[cursor] {
                if !path.insert(cursor).inserted { invalid.formUnion(path); break }
                cursor = parent
            }
        }
        let parents = candidates.filter { !invalid.contains($0.key) }
        self.parents = parents
        var visibility: [UInt32: Bool] = [:]
        func shown(_ id: UInt32) -> Bool {
            if let value = visibility[id] { return value }
            let result = nodes[id]?.state.isShown == true && !stale.contains(id) && (parents[id].map(shown) ?? true)
            visibility[id] = result; return result
        }
        let visible = Set(nodes.keys.filter(shown))
        self.visible = visible
        ownerAvailable = Set(nodes.keys.filter { !stale.contains($0) && (parents[$0].map(shown) ?? true) })
        enabled = Set(visible.filter { nodes[$0]?.state.isEnabled == true })
        focusable = Set(visible.filter { nodes[$0]?.state.permitsActivation == true })
        var priority: [UInt32:Int] = [:]
        for id in order where nodes[id] != nil && priority[id] == nil { priority[id] = priority.count }
        for id in nodes.keys.sorted() where priority[id] == nil { priority[id] = priority.count }
        let sorted = nodes.keys.sorted { priority[$0,default:0] < priority[$1,default:0] }
        var children: [UInt32:[UInt32]] = [:]
        for id in sorted { if let parent = parents[id] { children[parent,default:[]].append(id) } }
        var emitted: Set<UInt32> = [], stack: [UInt32] = []
        func emit(_ id: UInt32) {
            guard emitted.insert(id).inserted else { return }
            for child in children[id,default:[]] { emit(child) }
            stack.append(id)
        }
        for id in sorted { emit(id) }
        frontToBack = stack.filter { visible.contains($0) }
        ownerFirst = stack.reversed()
    }
    public func descendants(of owner: UInt32) -> [UInt32] {
        ownerFirst.filter { id in
            var parent = parents[id]
            while let current = parent { if current == owner { return true }; parent = parents[current] }
            return false
        }
    }
    private func enabledDialog(of owner: UInt32) -> UInt32? {
        let children = Set(descendants(of:owner))
        if children.contains(active), focusable.contains(active) { return active }
        return frontToBack.first { children.contains($0) && focusable.contains($0) }
    }
    public func focusTarget(for id: UInt32) -> UInt32? {
        guard visible.contains(id) else { return nil }
        if focusable.contains(id) { return id }
        if nodes[id]?.state.isEnabled == false { return enabledDialog(of:id) }
        // NOACTIVATE tooltips can receive pointer input, but focus belongs to
        // an eligible owner or that disabled owner's live enabled dialog.
        var parent = parents[id]
        while let owner = parent {
            if focusable.contains(owner) { return owner }
            if nodes[owner]?.state.isEnabled == false, let dialog = enabledDialog(of:owner) { return dialog }
            parent = parents[owner]
        }
        return nil
    }
}
