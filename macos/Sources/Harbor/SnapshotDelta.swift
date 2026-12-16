import Foundation

/// A bounded SSH exec exchange, separate from the member's terminal.
/// All filenames and file bytes travel on stdin, never in the command.
enum SnapshotDelta {
    static let block = 32768
    static let maximum = 24 * 1024 * 1024
    static let command = """
    python3 -I -c '
    import os, sys, stat, hashlib, json, base64
    req = json.loads(sys.stdin.buffer.readline())
    path, size = req["path"], req["size"]
    def digest(data):
        return hashlib.sha256(data).hexdigest()
    def load():
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
            s = os.fstat(f.fileno())
            if not stat.S_ISREG(s.st_mode) or s.st_size != size:
                raise ValueError()
            data = f.read(size+1)
            if len(data) != size or os.fstat(f.fileno()).st_mtime_ns != s.st_mtime_ns:
                raise ValueError()
            return data
    data = load()
    if "patch" in req:
        if digest(data) != req["base"]:
            raise ValueError()
        start = req["offset"]
        patch = base64.b64decode(req["patch"], validate=True)
        out = data[:start] + patch + data[start+len(patch):]
        if len(out) != size or digest(out) != req["digest"]:
            raise ValueError()
        with os.fdopen(os.open(req["temp"], os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as f:
            f.write(out)
        print(digest(out))
    else:
        changes = []
        for index, expected in enumerate(req["blocks"]):
            piece = data[index*32768:(index+1)*32768]
            if digest(piece) != expected:
                changes.append((index,piece))
        if len(changes) > 96 or len(changes)*4 > len(req["blocks"])*2:
            print("full")
        else:
            for i, piece in changes:
                print(str(i)+":"+base64.b64encode(piece).decode("ascii"))
            print(digest(data))
    '
    """

    static func query(_ path: String, base: Data) -> [String:Any] {
        var blocks = [String]()
        for start in stride(from:0,to:base.count,by:block) {
            blocks.append(SnapshotStore.hash(base[start..<min(start+block,base.count)]))
        }
        return ["path":path,"size":base.count,"blocks":blocks]
    }

    static func patch(_ path: String, temp: String, base: Data, next: Data) -> [String:Any]? {
        guard base.count == next.count, base.count <= maximum, base.count > 256*1024 else { return nil }
        guard let start = base.indices.first(where:{ base[$0] != next[$0] }),
              let last = base.indices.last(where:{ base[$0] != next[$0] }), last-start < block else { return nil }
        return ["path":path,"size":base.count,"temp":temp,"base":SnapshotStore.hash(base),
                "digest":SnapshotStore.hash(next),"offset":start,"patch":next[start...last].base64EncodedString()]
    }

    static func decode(_ lines: [String], base: Data) throws -> (Data,Int) {
        guard let digest = lines.last, lines.count <= 97 else { throw SnapshotFailure.damaged }
        var output = base, previous = -1, received = 0
        for line in lines.dropLast() {
            let parts = line.split(separator:":")
            guard parts.count == 2, let index = Int(parts[0]), index > previous,
                  index < (base.count+block-1)/block,
                  let bytes = Data(base64Encoded:String(parts[1])),
                  bytes.count == min(block,base.count-index*block) else { throw SnapshotFailure.damaged }
            let offset = index*block
            output.replaceSubrange(offset..<offset+bytes.count,with:bytes)
            previous = index
            received += bytes.count
        }
        guard SnapshotStore.hash(output) == digest else { throw SnapshotFailure.damaged }
        return (output,received)
    }
}
