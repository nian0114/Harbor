import Foundation
import Darwin

/// Device-local metadata only. The random ID also names the Core's private
/// partial; neither credentials nor file contents enter this journal.
public struct SftpCheckpoint: Codable, Equatable {
    public enum Direction: String, Codable { case upload, download }
    public var id = UUID()
    public var direction: Direction
    public var hostID, endpoint, source, destination, sourceLabel, destinationLabel: String
    public var size: UInt64, mtime: Int64, mode: UInt32, policy: Int32
    public var done: UInt64 = 0
    public var partial: String? = nil
    public var updated = Date()
    public init(direction: Direction, hostID: String, endpoint: String, source: String,
                destination: String, sourceLabel: String, destinationLabel: String,
                size: UInt64, mtime: Int64, mode: UInt32, policy: Int32) {
        self.direction=direction;self.hostID=hostID;self.endpoint=endpoint
        self.source=source;self.destination=destination;self.sourceLabel=sourceLabel
        self.destinationLabel=destinationLabel;self.size=size;self.mtime=mtime;self.mode=mode;self.policy=policy
    }
    public var valid: Bool {
        !hostID.isEmpty && hostID.utf8.count <= 256 && endpoint.utf8.count == 64
        && endpoint.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        && [source,destination].allSatisfy { $0.hasPrefix("/") && !$0.utf8.contains(0) && $0.utf8.count <= 16384 }
        && [sourceLabel,destinationLabel].allSatisfy { $0.utf8.count <= 4096 }
        && (0...2).contains(policy) && updated.timeIntervalSince1970.isFinite
        && (partial == nil || (partial!.hasPrefix("/") && partial!.utf8.count <= 16384 && !partial!.utf8.contains(0)))
    }
}

/// Call on a disk queue. Stable descriptors, bounded reads and atomic private
/// replacement keep an interrupted write from destroying older checkpoints.
public final class SftpCheckpointFile {
    public enum Failure: Error { case unsafeFile, invalid, io(Int32) }
    private let directory: URL
    private let limit = 2 * 1024 * 1024
    public init(directory: URL) { self.directory=directory }
    private func openDirectory() throws -> Int32 {
        if mkdir(directory.path,0o700) != 0 && errno != EEXIST { throw Failure.io(errno) }
        let fd = open(directory.path,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io(errno) }
        var st=stat()
        guard fstat(fd,&st)==0, st.st_uid==geteuid(),st.st_mode&0o077==0 else {
            close(fd);throw Failure.unsafeFile
        }
        return fd
    }
    public func read() throws -> [SftpCheckpoint] {
        let dir=try openDirectory();defer { close(dir) }
        let fd=openat(dir,"transfers.json",O_RDONLY|O_CLOEXEC|O_NOFOLLOW)
        if fd<0 && errno==ENOENT { return [] }
        guard fd>=0 else { throw Failure.io(errno) };defer { close(fd) }
        var st=stat()
        guard fstat(fd,&st)==0,st.st_mode&S_IFMT==S_IFREG,st.st_uid==geteuid(),
              st.st_mode&0o077==0,st.st_nlink==1,st.st_size>=0,st.st_size<=limit else { throw Failure.unsafeFile }
        var data=Data(count:Int(st.st_size))
        try data.withUnsafeMutableBytes { buffer in
            var offset=0
            while offset<buffer.count {
                let n=Darwin.read(fd,buffer.baseAddress!.advanced(by:offset),buffer.count-offset)
                if n<0 && errno==EINTR { continue }
                guard n>0 else { throw Failure.io(errno) };offset+=n
            }
        }
        let records=try JSONDecoder().decode([SftpCheckpoint].self,from:data)
        guard records.count<=500,records.allSatisfy(\.valid),Set(records.map(\.id)).count==records.count else { throw Failure.invalid }
        return records
    }
    public func write(_ records:[SftpCheckpoint]) throws {
        guard records.count<=500,records.allSatisfy(\.valid),Set(records.map(\.id)).count==records.count else { throw Failure.invalid }
        let data=try JSONEncoder().encode(records);guard data.count<=limit else { throw Failure.invalid }
        let dir=try openDirectory();defer { close(dir) }
        let name=".transfers-"+UUID().uuidString
        let fd=openat(dir,name,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0 else { throw Failure.io(errno) }
        defer { close(fd);unlinkat(dir,name,0) }
        try data.withUnsafeBytes { buffer in
            var offset=0
            while offset<buffer.count {
                let n=Darwin.write(fd,buffer.baseAddress!.advanced(by:offset),buffer.count-offset)
                if n<0 && errno==EINTR { continue }
                guard n>0 else { throw Failure.io(errno) };offset+=n
            }
        }
        guard fsync(fd)==0,renameat(dir,name,dir,"transfers.json")==0,fsync(dir)==0 else { throw Failure.io(errno) }
    }
}
