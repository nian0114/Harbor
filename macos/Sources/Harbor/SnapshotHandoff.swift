import Foundation

@MainActor final class SnapshotHandoff {
    struct History: Codable {
        var base = SnapshotTree()
        var undo: Restore?
        var pending: Restore?
    }
    struct Restore: Codable {
        let before, after, previous: SnapshotTree

        var paths: Set<String> {
            Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        }

        // A retry starts with a fresh scan. Carry forward only writes still visible
        // on the target, leaving unrelated changes made between attempts intact.
        func originalTarget(_ current: SnapshotTree) -> SnapshotTree {
            var original = current
            for path in paths where current[path] == after[path] {
                original[path] = before[path]
            }
            return original
        }
    }
    private static var writing = Set<String>()
    let source, target: SnapshotEndpoint
    let store: SnapshotStore
    private var manifest: URL?
    private var history = History()
    private var filter = SnapshotFilter()
    private var beforeScan = Data()
    private var restoring = false

    init(source: SnapshotEndpoint,target: SnapshotEndpoint,store: SnapshotStore) {
        self.source = source
        self.target = target
        self.store = store
    }

    private func load() throws -> Data {
        guard let manifest else { throw SnapshotFailure.unavailable }
        if !FileManager.default.fileExists(atPath:manifest.path) { return Data() }
        return try store.openFile(manifest)
    }

    private func save() throws {
        guard let manifest else { throw SnapshotFailure.unavailable }
        try store.seal(JSONEncoder().encode(history),to:manifest)
    }

    private func configure() async throws -> String {
        let a = try await source.rules(store:store), b = try await target.rules(store:store)
        filter = SnapshotFilter(patterns:Array(Set(a+b)).sorted())
        let left = source.canonical, right = target.canonical
        if source.identity.components(separatedBy:"\0").first == target.identity.components(separatedBy:"\0").first {
            guard left != right, !left.hasPrefix(right+"/"), !right.hasPrefix(left+"/") else { throw SnapshotFailure.unsafePath }
        }
        let key = try JSONEncoder().encode([source.identity,target.identity,left,right]+filter.patterns)
        return SnapshotStore.hash(key)
    }

    func preview(undo: Bool = false) async throws -> SnapshotPlan {
        let key = try await configure()
        manifest = store.root.appendingPathComponent(key+".json")
        restoring = undo
        beforeScan = try load()
        history = beforeScan.isEmpty ? History() : try JSONDecoder().decode(History.self,from:beforeScan)
        target.known = history.base
        source.known = history.base
        let current = try await target.scan(store:store,filter:filter)
        if undo {
            guard let restore = history.pending ?? history.undo else { throw SnapshotFailure.unavailable }
            var desired = current
            for path in restore.paths {
                guard current[path] == restore.after[path] || current[path] == restore.before[path] else { throw SnapshotFailure.changed }
                desired[path] = restore.before[path]
            }
            return try SnapshotPlan(base:current,source:desired,target:current,store:store)
        }
        let incoming = try await source.scan(store:store,filter:filter)
        return try SnapshotPlan(base:history.base,source:incoming,target:current,store:store)
    }

    func apply(_ plan: SnapshotPlan) async throws {
        guard plan.conflicts.isEmpty, Self.writing.insert(target.identity).inserted else { throw SnapshotFailure.conflict }
        defer { Self.writing.remove(target.identity) }
        let key = try await configure()
        guard manifest?.lastPathComponent == key+".json", try load() == beforeScan else { throw SnapshotFailure.changed }
        var unique = Set<String>()
        for (path,entry) in plan.proposed {
            let parent = (path as NSString).deletingLastPathComponent
            guard unique.insert(path.lowercased()).inserted,
                  parent.isEmpty || plan.proposed[parent]?.directory == true,
                  plan.target[path] == nil || plan.target[path]?.directory == entry.directory else { throw SnapshotFailure.conflict }
        }
        if !restoring {
            guard try await source.scan(store:store,filter:filter) == plan.source else { throw SnapshotFailure.changed }
        }
        guard try await target.scan(store:store,filter:filter) == plan.target else { throw SnapshotFailure.changed }
        if !restoring && (!plan.paths.isEmpty || history.pending != nil) {
            let original = history.pending?.originalTarget(plan.target) ?? plan.target
            history.pending = Restore(before:original,after:plan.proposed,previous:history.base)
            try save()
        }
        let removed = plan.paths.filter { plan.proposed[$0] == nil }.sorted(by:>)
        let written = plan.paths.filter { plan.proposed[$0] != nil }.sorted()
        for path in removed + written {
            try Task.checkCancellation()
            if !restoring && plan.proposed[path] == nil {
                guard try await source.stat(source.root+"/"+path) == nil else { throw SnapshotFailure.changed }
            }
            try await target.write(path,old:plan.target[path],new:plan.proposed[path],store:store)
        }
        guard try await target.scan(store:store,filter:filter) == plan.proposed else { throw SnapshotFailure.changed }
        if restoring, let restore = history.pending ?? history.undo {
            history.base = restore.previous
            if history.pending == nil { history.undo = nil }
        } else {
            if let pending = history.pending, !pending.paths.isEmpty { history.undo = pending }
            // Only identical files form a common ancestor. Keep the previous ancestor for divergent copies.
            for path in Set(history.base.keys).union(plan.source.keys) where plan.source[path] == plan.proposed[path] {
                history.base[path] = plan.source[path]
            }
        }
        history.pending = nil
        try save()
    }
}
