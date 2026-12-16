import Foundation

@MainActor final class SnapshotHandoff {
    struct History: Codable {
        var base = SnapshotTree()
        var undo: Restore?
        var pending: Restore?
    }
    struct Recovery: Codable, Equatable {
        let key, targetHash, root, canonical, origin: String
        let patterns, targetRules: [String]
        let date: Date

        func matches(host: String) -> Bool {
            SnapshotStore.hash(Data((host+"\0"+root).utf8)) == targetHash
        }
    }

    static func recoveries(store: SnapshotStore, host: String) throws -> [Recovery] {
        var records = [Recovery]()
        for name in try FileManager.default.contentsOfDirectory(atPath:store.root.path) where name.hasSuffix(".json") {
            let bytes = try store.openFile(store.root.appendingPathComponent(name))
            let history = try JSONDecoder().decode(History.self,from:bytes)
            if let record = (history.pending ?? history.undo)?.recovery,
               record.key+".json" == name, record.matches(host:host) { records.append(record) }
        }
        return records.sorted { $0.date > $1.date }
    }

    struct Restore: Codable {
        let before, after, previous: SnapshotTree
        var recovery: Recovery?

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
    let source: SnapshotEndpoint?
    let target: SnapshotEndpoint
    let recovery: Recovery?
    private let sourceName: String
    private var targetRules = [String]()
    let store: SnapshotStore
    private var manifest: URL?
    private var history = History()
    private var filter = SnapshotFilter()
    private var beforeScan = Data()
    private var restoring = false

    init(source: SnapshotEndpoint?,target: SnapshotEndpoint,store: SnapshotStore,sourceName: String = "") {
        self.source = source
        self.sourceName = sourceName
        recovery = nil
        self.target = target
        self.store = store
    }

    init(recovery: Recovery,target: SnapshotEndpoint,store: SnapshotStore) {
        self.recovery = recovery
        source = nil
        sourceName = recovery.origin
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
        if let recovery {
            guard recovery.targetHash == SnapshotStore.hash(Data(target.identity.utf8)),
                  recovery.key.count == 64, recovery.key.allSatisfy({ $0.isHexDigit }),
                  try await target.rules(store:store) == recovery.targetRules,
                  target.canonical == recovery.canonical else { throw SnapshotFailure.changed }
            filter = SnapshotFilter(patterns:recovery.patterns)
            return recovery.key
        }
        guard let source else { throw SnapshotFailure.unavailable }
        let a = try await source.rules(store:store), b = try await target.rules(store:store)
        targetRules = b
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
        restoring = undo || recovery != nil
        beforeScan = try load()
        history = beforeScan.isEmpty ? History() : try JSONDecoder().decode(History.self,from:beforeScan)
        target.known = history.base
        if let recovery, (history.pending ?? history.undo)?.recovery != recovery { throw SnapshotFailure.changed }
        let current = try await target.scan(store:store,filter:filter)
        if restoring {
            guard let restore = history.pending ?? history.undo else { throw SnapshotFailure.unavailable }
            var desired = current
            for path in restore.paths {
                guard current[path] == restore.after[path] || current[path] == restore.before[path] else { throw SnapshotFailure.changed }
                desired[path] = restore.before[path]
            }
            return try SnapshotPlan(base:current,source:desired,target:current,store:store)
        }
        guard let source else { throw SnapshotFailure.unavailable }
        source.known = history.base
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
            guard let source, try await source.scan(store:store,filter:filter) == plan.source else { throw SnapshotFailure.changed }
        }
        guard try await target.scan(store:store,filter:filter) == plan.target else { throw SnapshotFailure.changed }
        if !restoring && (!plan.paths.isEmpty || history.pending != nil) {
            let original = history.pending?.originalTarget(plan.target) ?? plan.target
            guard let source else { throw SnapshotFailure.unavailable }
            let record = Recovery(key:key,targetHash:SnapshotStore.hash(Data(target.identity.utf8)),
                                  root:target.root,canonical:target.canonical,origin:sourceName+" · "+source.root,
                                  patterns:filter.patterns,targetRules:targetRules,date:Date())
            history.pending = Restore(before:original,after:plan.proposed,previous:history.base,recovery:record)
            try save()
        }
        let removed = plan.paths.filter { plan.proposed[$0] == nil }.sorted(by:>)
        let written = plan.paths.filter { plan.proposed[$0] != nil }.sorted()
        for path in removed + written {
            try Task.checkCancellation()
            if !restoring && plan.proposed[path] == nil {
                guard let source, try await source.stat(source.root+"/"+path) == nil else { throw SnapshotFailure.changed }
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
