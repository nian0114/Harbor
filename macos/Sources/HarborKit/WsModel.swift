import Foundation

/// 工作区分屏树模型（对齐 linux hb-workspace.c 的 WsNode 树语义）：
///   叶 = 会话 pane；内节点 = 分屏容器。
///   horizontal=true  → 左右排布（"split right"，对应 GTK HORIZONTAL /
///   AppKit NSSplitView.isVertical=true）。
///   split：目标叶被内节点顶替（a=旧叶 start, b=新叶 end）。
///   removeLeaf：兄弟顶替父节点位置；焦点自动落到剩余首叶。
/// 纯模型无 AppKit 依赖，供 Harbor 渲染层与 HarborTests 单测共用。
public final class WsModel {
    public final class Node {
        public weak var parent: Node?
        public var a: Node?            // 内节点：start（左/上）子
        public var b: Node?            // 内节点：end（右/下）子
        public var horizontal = true
        public var frac: Float = 0.5   // a 侧所占比例
        public let leafId: UUID?       // 非 nil → 叶
        public var isLeaf: Bool { leafId != nil }
        public init(leafId: UUID?) { self.leafId = leafId }
    }

    public private(set) var root: Node
    public private(set) var focused: Node
    public private(set) var leafCount = 1
    public let maxPanes = 6

    public init(firstId: UUID) {
        root = Node(leafId: firstId)
        focused = root
    }

    public var layoutSnapshot: SessionLayout.Split {
        func capture(_ node:Node) -> SessionLayout.Split {
            if let id = node.leafId { return .init(paneID:id) }
            return .init(horizontal:node.horizontal,fraction:Double(node.frac),first:capture(node.a!),second:capture(node.b!))
        }
        return capture(root)
    }

    public convenience init(layout:SessionLayout.Split,focusedPaneID:UUID? = nil) throws {
        let ids = try layout.paneIDs()
        guard !ids.isEmpty,ids.count <= 6,Set(ids).count == ids.count,
              focusedPaneID.map({ ids.contains($0) }) ?? true else { throw SessionLayoutError.invalid }
        self.init(firstId:ids[0])
        func restore(_ value:SessionLayout.Split,parent:Node? = nil) -> Node {
            let node = Node(leafId:value.paneID); node.parent = parent
            node.horizontal = value.horizontal; node.frac = Float(value.fraction)
            if !node.isLeaf {
                node.a = restore(value.children[0],parent:node)
                node.b = restore(value.children[1],parent:node)
            }
            return node
        }
        root = restore(layout); leafCount = ids.count
        focused = leaf(focusedPaneID ?? ids[0])!
    }

    /// 按布局顺序（中序 = 屏幕上从左到右/从上到下）列出全部叶。
    public var leaves: [Node] {
        var out: [Node] = []
        func walk(_ n: Node) {
            if n.isLeaf { out.append(n) }
            else { n.a.map(walk); n.b.map(walk) }
        }
        walk(root)
        return out
    }

    public func leaf(_ id: UUID) -> Node? {
        leaves.first { $0.leafId == id }
    }

    public var canSplit: Bool { leafCount < maxPanes }

    /// target 叶分裂：内节点顶替 target 的位置，a=target b=newLeaf。
    /// 返回新建的内节点；target 已满员返回 nil。
    @discardableResult
    public func split(target: Node, newLeaf: Node,
                      horizontal: Bool, frac: Float = 0.5) -> Node? {
        guard target.isLeaf, leaves.contains(where: { $0 === target }),
              newLeaf.isLeaf, newLeaf.parent == nil,
              !leaves.contains(where: { $0.leafId == newLeaf.leafId }),
              leafCount < maxPanes else { return nil }
        let inner = Node(leafId: nil)
        inner.horizontal = horizontal
        inner.frac = min(0.82,max(0.18,frac))
        inner.parent = target.parent
        inner.a = target
        inner.b = newLeaf
        target.parent = inner
        newLeaf.parent = inner
        if let gp = inner.parent {
            if gp.a === target { gp.a = inner } else { gp.b = inner }
        } else {
            root = inner
        }
        leafCount += 1
        return inner
    }

    /// 摘除叶子：兄弟顶替父节点的位置（对齐 remove_leaf）。
    /// n 是根（唯一叶）→ 不删（由调用方决定关 tab）。返回被提升的兄弟，
    /// 或 nil（n 非叶/不存在）。
    @discardableResult
    public func removeLeaf(_ n: Node) -> Node? {
        guard n.isLeaf, leaves.contains(where: { $0 === n }), let pn = n.parent else { return nil }
        let sib = (pn.a === n) ? pn.b : pn.a
        guard let sib else { return nil }
        let gp = pn.parent
        sib.parent = gp
        if let gp {
            if gp.a === pn { gp.a = sib } else { gp.b = sib }
        } else {
            root = sib
        }
        n.parent = nil; pn.a = nil; pn.b = nil; pn.parent = nil
        leafCount -= 1
        if focused === n, let first = leaves.first { focused = first }
        return sib
    }

    public func setFocus(_ n: Node) {
        if n.isLeaf, leaves.contains(where: { $0 === n }) { focused = n }
    }
    public enum Dock: String, CaseIterable { case left, right, top, bottom, center }

    /// Moves the existing nodes; session and scrollback identities remain unchanged.
    @discardableResult
    public func dock(_ source: UUID, beside target: UUID, zone: Dock) -> Bool {
        guard source != target, let src = leaf(source), let dst = leaf(target) else { return false }
        let previousFocus = focused.leafId
        if zone == .center {
            let sp = src.parent, dp = dst.parent
            let sa = sp?.a === src, da = dp?.a === dst
            if sa { sp?.a = dst } else { sp?.b = dst }
            if da { dp?.a = src } else { dp?.b = src }
            src.parent = dp; dst.parent = sp
        } else {
            guard removeLeaf(src) != nil,
                  let inner = split(target: dst, newLeaf: src,
                                    horizontal: zone == .left || zone == .right) else { return false }
            if zone == .left || zone == .top { inner.a = src; inner.b = dst }
        }
        if let previousFocus, let n = leaf(previousFocus) { setFocus(n) }
        return true
    }

    /// Batch creation uses a balanced alternating split tree in selection order.
    public func balance(orderedIDs: [UUID]) {
        let byID = Dictionary(uniqueKeysWithValues: leaves.map { ($0.leafId!, $0) })
        guard orderedIDs.count == leafCount, Set(orderedIDs) == Set(byID.keys) else { return }
        let nodes = orderedIDs.compactMap { byID[$0] }
        func build(_ nodes: ArraySlice<Node>, horizontal: Bool) -> Node {
            if nodes.count == 1 { return nodes.first! }
            let middle = nodes.startIndex+(nodes.count+1)/2
            let node = Node(leafId:nil); node.horizontal = horizontal
            node.a = build(nodes[..<middle],horizontal:!horizontal)
            node.b = build(nodes[middle...],horizontal:!horizontal)
            node.a?.parent = node; node.b?.parent = node
            return node
        }
        root = build(nodes[...],horizontal:true); root.parent = nil
        focused = nodes[0]
    }

    /// Reuses every leaf, including panes beyond the first four.
    public func grid(orderedIDs: [UUID]? = nil) {
        guard leafCount >= 4 else { return }
        let existing = leaves, focus = focused
        let nodes: [Node]
        if let orderedIDs {
            // The UI owns creation order independently of the current tree.
            // Reject incomplete/duplicate input before mutating any parents.
            let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.leafId!, $0) })
            guard orderedIDs.count == leafCount, Set(orderedIDs) == Set(byID.keys) else { return }
            nodes = orderedIDs.compactMap { byID[$0] }
        } else { nodes = existing }
        func pair(_ a: Node, _ b: Node, horizontal: Bool) -> Node {
            let node = Node(leafId:nil); node.a = a; node.b = b
            node.horizontal = horizontal; a.parent = node; b.parent = node; return node
        }
        root = pair(pair(nodes[0],nodes[1],horizontal:true),
                    pair(nodes[2],nodes[3],horizontal:true),horizontal:false)
        for node in nodes.dropFirst(4) { root = pair(root,node,horizontal:true) }
        root.parent = nil; focused = focus
    }

}
