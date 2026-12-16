import Foundation
import CryptoKit
import HarborKit
import Security
import Darwin

enum SnapshotFailure: Error {
    case unsafePath, changed, disconnected, conflict, damaged, unavailable, resumeMismatch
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
final class SnapshotStore {
    let root: URL
    private let key: SymmetricKey
    private let lock: Int32
    private static let version = Data("HBS1".utf8)

    init(_ root: URL, secrets: LocalSecretStore? = nil) throws {
        self.root = root
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd = open(root.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SnapshotFailure.unsafePath }
        guard flock(fd,LOCK_EX | LOCK_NB) == 0, fchmod(fd,0o700) == 0 else {
            close(fd)
            throw SnapshotFailure.unavailable
        }
        lock = fd
        let marker = root.appendingPathComponent(".sealed")
        let started = root.appendingPathComponent(".migrating")
        let initialized = FileManager.default.fileExists(atPath:marker.path)
        let migrating = FileManager.default.fileExists(atPath:started.path)
        let secret = secrets ?? LocalSecretStore(service:"Harbor.workspace-snapshots.v1",
            account:Self.hash(Data(root.resolvingSymlinksInPath().path.utf8)))
        do {
            let (status,stored) = secret.read()
            if status == errSecItemNotFound && !initialized && !migrating {
                let generated = SymmetricKey(size:.bits256)
                try secret.save(generated.withUnsafeBytes { Data($0) })
                key = generated
            } else {
                guard status == errSecSuccess, let stored, stored.count == 32 else { throw SnapshotFailure.unavailable }
                key = SymmetricKey(data:stored)
            }
        } catch { close(fd); throw error }
        if initialized {
            guard try openFile(marker) == Self.version else { throw SnapshotFailure.damaged }
        } else {
            if migrating {
                guard try openFile(started) == Self.version else { throw SnapshotFailure.damaged }
            } else { try seal(Self.version,to:started) }
            try migrate()
            try seal(Self.version,to:marker)
        }
        if FileManager.default.fileExists(atPath:started.path) { try FileManager.default.removeItem(at:started) }
        try collect()
    }

    deinit { close(lock) }

    private func collect() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath:root.path)
        var live = Set<String>()
        for name in files where name.hasSuffix(".json") {
            let file = root.appendingPathComponent(name)
            let history = try JSONDecoder().decode(SnapshotHandoff.History.self,from:openFile(file))
            live.formUnion(history.base.values.compactMap { $0.digest })
            if let undo = history.undo {
                for tree in [undo.before,undo.after,undo.previous] {
                    live.formUnion(tree.values.compactMap { $0.digest })
                }
            }
        }
        for name in files {
            let orphan = name.count == 64 && name.allSatisfy { $0.isHexDigit } && !live.contains(name)
            let staging = name.hasPrefix("stage-") && name.count == 70 && name.dropFirst(6).allSatisfy { $0.isHexDigit }
            let partial = name.hasPrefix(".harbor-resume-") && name.count == 79 && name.dropFirst(15).allSatisfy { $0.isHexDigit }
            let checkpoint = name.hasPrefix("download-") && name.count == 73 && name.dropFirst(9).allSatisfy { $0.isHexDigit }
            guard orphan || staging || partial || checkpoint || UUID(uuidString:name) != nil else { continue }
            let file = root.appendingPathComponent(name)
            let attrs = try file.resourceValues(forKeys:[.isRegularFileKey,.contentModificationDateKey])
            guard attrs.isRegularFile == true else { continue }
            if checkpoint && (attrs.contentModificationDate ?? Date()).timeIntervalSinceNow > -7*86400 { continue }
            try FileManager.default.removeItem(at:file)
        }
    }

    private func migrate() throws {
        for name in try FileManager.default.contentsOfDirectory(atPath:root.path) {
            let file = root.appendingPathComponent(name)
            let id = file.deletingPathExtension().lastPathComponent
            guard id.count == 64, id.allSatisfy({ $0.isHexDigit }), name == id || name == id+".json" else { continue }
            guard try file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw SnapshotFailure.unsafePath }
            let bytes = try Data(contentsOf:file)
            if name == id && Self.hash(bytes) == id { try seal(bytes,to:file) }
            else if name != id && bytes.first == 123 {
                _ = try JSONDecoder().decode(SnapshotHandoff.History.self,from:bytes)
                try seal(bytes,to:file)
            } else { _ = try openFile(file) }
        }
    }

    func seal(_ data: Data,to file: URL) throws {
        let box = try AES.GCM.seal(data,using:key,authenticating:Data(file.lastPathComponent.utf8))
        guard let payload = box.combined else { throw SnapshotFailure.damaged }
        try (Self.version + payload).write(to:file,options:.atomic)
    }
    func openFile(_ file: URL) throws -> Data {
        let bytes = try Data(contentsOf:file)
        guard bytes.starts(with:Self.version) else { throw SnapshotFailure.damaged }
        let box = try AES.GCM.SealedBox(combined:bytes.dropFirst(Self.version.count))
        return try AES.GCM.open(box,using:key,authenticating:Data(file.lastPathComponent.utf8))
    }
    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    }
    func url(_ digest: String) throws -> URL {
        guard digest.utf8.count == 64, digest.allSatisfy({ $0.isHexDigit }) else { throw SnapshotFailure.damaged }
        return root.appendingPathComponent(digest)
    }
    func transferID(_ identity: String, _ path: String, _ digest: String) -> String {
        let data = Data([identity,path,digest].joined(separator:"\0").utf8)
        return HMAC<SHA256>.authenticationCode(for:data,using:key).map { String(format:"%02x",$0) }.joined()
    }
    func read(_ digest: String) throws -> Data {
        let bytes = try openFile(url(digest))
        guard Self.hash(bytes) == digest else { throw SnapshotFailure.damaged }
        return bytes
    }
    func save(_ bytes: Data) throws -> String {
        let id = Self.hash(bytes), file = try url(id)
        if FileManager.default.fileExists(atPath:file.path) { _ = try read(id) }
        else { try seal(bytes,to:file) }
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
