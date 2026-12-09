import Foundation
import CHarbor
import Darwin

/// Bounded, read-only recording reader. A stable fd and pread avoid mapping a
/// file that may still grow or be truncated after an interrupted recording.
public final class TerminalRecordingFile {
    public enum Failure: Error { case invalid, tooLarge, io, outOfMemory, cancelled }
    struct Frame { let type:UInt8, offset:UInt64, payload:Int64, length:Int, time:UInt64 }
    public let url:URL
    public private(set) var rows:Int32=24, columns:Int32=80
    public private(set) var duration:UInt64=0, complete=false
    private var fd:Int32 = -1
    private var frames:[Frame]=[]
    public init(url:URL) throws {
        self.url=url
        guard url.isFileURL else { throw Failure.invalid }
        fd=Darwin.open(url.path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.io }
        var accepted=false
        defer { if !accepted { Darwin.close(fd);fd = -1 } }
        var attributes=stat()
        guard fstat(fd,&attributes)==0,(attributes.st_mode&S_IFMT)==S_IFREG else { throw Failure.invalid }
        guard attributes.st_size >= 28,attributes.st_size <= 4*1024*1024*1024 else { throw Failure.tooLarge }
        let size=Int64(attributes.st_size);var position:Int64=0,lastTime:UInt64=0
        while size-position >= 28 {
            guard frames.count < 2_000_000 else { throw Failure.tooLarge }
            let header=try read(at:position,length:28)
            guard Array(header.prefix(4)) == [72,66,80,84],header[4]==1,header[6]==0,header[7]==0 else { throw Failure.invalid }
            let length=Int(Self.number(header,8,4)),offset=Self.number(header,12,8),time=Self.number(header,20,8),type=header[5]
            guard length <= 128*1024,offset==UInt64(position)+28+UInt64(length),time>=lastTime,time<=365*24*60*60*1000 else { throw Failure.invalid }
            if Int64(length)>size-position-28 { break } // intact prefix after disk failure/crash
            guard [72,79,90,82,88].contains(type),!(complete) else { throw Failure.invalid }
            let item=Frame(type:type,offset:offset,payload:position+28,length:length,time:time)
            if frames.isEmpty {
                guard type==72,let metadata=try JSONSerialization.jsonObject(with:read(at:item.payload,length:length)) as? [String:Any],
                      metadata["format"] as? String == "harbor-recording",metadata["version"] as? Int == 1,
                      metadata["input"] as? Bool == false,let r=metadata["rows"] as? Int,let c=metadata["cols"] as? Int,
                      (1...1000).contains(r),(1...1000).contains(c) else { throw Failure.invalid }
                rows=Int32(r);columns=Int32(c)
            } else if type==72 { throw Failure.invalid }
            if type==79 { guard length<=65536 else { throw Failure.invalid } }
            if type==82 {
                let grid=try read(at:item.payload,length:length)
                guard length==8,(1...1000).contains(Self.number(grid,0,4)),(1...1000).contains(Self.number(grid,4,4)) else { throw Failure.invalid }
            }
            if type==88 {
                guard let end=try JSONSerialization.jsonObject(with:read(at:item.payload,length:length)) as? [String:Any],end["reason"] as? String == "recording_end",
                      let code=end["exit_code"] as? Int,(-1...255).contains(code) else { throw Failure.invalid }
                complete=true
            }
            frames.append(item);lastTime=time;duration=time;position+=28+Int64(length)
        }
        guard !frames.isEmpty else { throw Failure.invalid }
        if position != size { complete=false }
        accepted=true
    }
    deinit { if fd >= 0 { Darwin.close(fd) } }
    private static func number(_ bytes:Data,_ start:Int,_ count:Int) -> UInt64 {
        bytes[start..<start+count].reduce(UInt64(0)) { ($0<<8)|UInt64($1) }
    }
    private func read(at offset:Int64,length:Int) throws -> Data {
        var data=Data(count:length)
        try data.withUnsafeMutableBytes { buffer in
            var done=0
            while done<length {
                let n=pread(fd,buffer.baseAddress!.advanced(by:done),length-done,off_t(offset)+off_t(done))
                if n<0 && errno==EINTR { continue }
                guard n>0 else { throw Failure.io };done+=n
            }
        }
        return data
    }
    /// State is advanced on one background queue. Its VT remains safe for the
    /// main-thread renderer; seeks build another state before the view swaps it.
    public final class State {
        public let vt:OpaquePointer
        fileprivate var cursor=0
        fileprivate init(rows:Int32,columns:Int32,scrollback:Int32) throws {
            guard let pointer=hb_vt_new(rows,columns,scrollback) else { throw Failure.outOfMemory }
            vt=pointer
        }
        deinit { hb_vt_free(vt) }
    }
    public func newState(scrollback:Int32=10000) throws -> State {
        try State(rows:rows,columns:columns,scrollback:scrollback)
    }
    @discardableResult
    public func advance(_ state:State,to time:UInt64,cancelled:()->Bool = { false }) throws -> Bool {
        var changed=false
        while state.cursor<frames.count,frames[state.cursor].time<=time {
            if cancelled() { throw Failure.cancelled }
            let item=frames[state.cursor]
            if item.type==79 || item.type==90 {
                let payload=try read(at:item.payload,length:item.length)
                try payload.withUnsafeBytes { buffer in
                    var frame=hb_persist_frame();frame.type=Int8(bitPattern:item.type);frame.length=UInt32(item.length)
                    frame.offset=item.offset;frame.time_ms=item.time;frame.payload=buffer.bindMemory(to:UInt8.self).baseAddress
                    var bytes:UnsafeMutablePointer<UInt8>?,length=0
                    guard hb_persist_output(&frame,&bytes,&length)==HB_OK,let bytes else { throw Failure.invalid }
                    defer { free(bytes) }
                    bytes.withMemoryRebound(to:CChar.self,capacity:length) { hb_vt_feed(state.vt,$0,length) }
                }
                changed=true
            } else if item.type==82 {
                let grid=try read(at:item.payload,length:8)
                hb_vt_resize(state.vt,Int32(Self.number(grid,0,4)),Int32(Self.number(grid,4,4)));changed=true
            }
            state.cursor+=1
        }
        return changed
    }
}
