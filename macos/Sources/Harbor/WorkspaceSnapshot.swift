import Foundation
import CryptoKit
import Darwin

enum SnapshotFailure: Error {
    case unsafePath, changed, disconnected, conflict, damaged, unavailable
}

struct SnapshotEntry: Codable, Equatable {
    let digest: String?
    let mode: UInt32
    var directory: Bool { digest == nil }
}
typealias SnapshotTree = [String:SnapshotEntry]

struct SnapshotFilter {
    var patterns: [String] = []
    static func valid(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") &&
        !name.contains("\u{fffd}") && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    func excludes(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if [".git",".hg",".svn",".ssh",".aws",".gnupg",".kube",".npmrc",".netrc",".docker",
            "credentials","credentials.json","auth.json","node_modules","build","dist",".build",
            "deriveddata",".cache","__pycache__",".venv",".ds_store",".harborignore"].contains(name)
            || name.hasPrefix(".env") || name.hasPrefix("id_") || name.hasPrefix(".harbor-")
            || [".key",".pem",".p12",".pfx",".jks",".tmp",".swp","~"].contains(where:name.hasSuffix) { return true }
        return patterns.contains { pattern in
            fnmatch(pattern,pattern.contains("/") ? path : (path as NSString).lastPathComponent,FNM_PATHNAME) == 0
        }
    }
}

/// Private content-addressed blobs. Manifests never contain paths to arbitrary local files.
struct SnapshotStore {
    let root: URL
    init(_ root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }
    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    }
    func url(_ digest: String) throws -> URL {
        guard digest.utf8.count == 64, digest.allSatisfy({ $0.isHexDigit }) else { throw SnapshotFailure.damaged }
        return root.appendingPathComponent(digest)
    }
    func read(_ digest: String) throws -> Data {
        let bytes = try Data(contentsOf:url(digest))
        guard Self.hash(bytes) == digest else { throw SnapshotFailure.damaged }
        return bytes
    }
    func save(_ bytes: Data) throws -> String {
        let id = Self.hash(bytes), file = try url(id)
        if !FileManager.default.fileExists(atPath:file.path) { try bytes.write(to:file,options:.atomic) }
        return id
    }

    // Only combine independent edits at unchanged line positions. Ambiguous edits need a decision.
    func merge(_ base: SnapshotEntry, _ incoming: SnapshotEntry, _ current: SnapshotEntry) throws -> SnapshotEntry? {
        guard let a = base.digest, let b = incoming.digest, let c = current.digest else { return nil }
        let mode = incoming.mode == base.mode ? current.mode : incoming.mode
        if a == b || a == c || b == c { return .init(digest:a == b ? c : b,mode:mode) }
        var lines = [[Substring]]()
        for key in [a,b,c] {
            let data = try read(key)
            guard data.count <= 1024*1024, !data.contains(0), let text = String(data:data,encoding:.utf8) else { return nil }
            lines.append(text.split(separator:"\n",omittingEmptySubsequences:false))
        }
        guard lines.allSatisfy({ $0.count == lines[0].count }) else { return nil }
        var result = lines[0]
        for i in result.indices {
            let old = result[i], left = lines[1][i], right = lines[2][i]
            if old.utf8.elementsEqual(left.utf8) { result[i] = right }
            else if old.utf8.elementsEqual(right.utf8) || left.utf8.elementsEqual(right.utf8) { result[i] = left }
            else { return nil }
        }
        return .init(digest:try save(Data(result.joined(separator:"\n").utf8)),mode:mode)
    }
}

struct SnapshotPlan {
    let source, target: SnapshotTree
    var proposed: SnapshotTree
    var conflicts = Set<String>()
    var merged = Set<String>()
    var paths: [String] {
        Set(proposed.keys).union(target.keys).filter { proposed[$0] != target[$0] }.union(conflicts).sorted()
    }

    init(base: SnapshotTree, source: SnapshotTree, target: SnapshotTree, store: SnapshotStore) throws {
        self.source = source
        self.target = target
        proposed = target
        for path in Set(base.keys).union(source.keys).union(target.keys) {
            let old = base[path], left = source[path], right = target[path]
            if left == right || left == old { continue }
            if right == old { proposed[path] = left }
            else if let old, let left, let right, let combined = try store.merge(old,left,right) {
                proposed[path] = combined
                merged.insert(path)
            } else { conflicts.insert(path) }
        }
    }
}
