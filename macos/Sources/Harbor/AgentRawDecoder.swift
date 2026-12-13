import Foundation
import CHarbor
import QuartzCore
import CoreVideo

private extension Data {
    func field<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> T {
        withUnsafeBytes { T(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:T.self)) }
    }
    func u16(_ offset: Int) -> Int { Int(field(offset,UInt16.self)) }
}

struct AgentRawDecoder {
    typealias Reader = (Int) throws -> Data
    private let read: Reader
    private var prefix = Data()
    private let maxWidth: Int, maxHeight: Int
    let fps: Int?
    private(set) var serial: UInt64 = 0
    private(set) var width = 0, height = 0
    private(set) var pixels = Data()
    private var h264: AgentH264?
    var requestIDR: (() throws -> Void)?
    var adaptive = false
    var allowDisposableSkip = false
    var pairedRefresh = false
    private(set) var skippedPictures = 0
    private var tier: Int?
    private var refreshed = false
    private(set) var refreshes = 0
    private var waitingSince: Double?
    private var requestedAt = 0.0
    private var lastWire: UInt64 = 0
    private(set) var recoveryStart: Double?
    private(set) var rejectedPictures = 0
    private(set) var requests = 0
    private(set) var image: CVPixelBuffer?
    private(set) var times = FramePacingStats.Times()
    private static let invalid = CocoaError(.fileReadCorruptFile)

    init(read: @escaping Reader) throws {
        self.read = read
        let hello = try read(16)
        guard hello.count == 16 else { throw Self.invalid }
        if hello.starts(with:"HAV1".utf8) {
            prefix = hello
            maxWidth = 1280
            maxHeight = 720
            fps = nil
        } else {
            let w = hello.u16(8), h = hello.u16(10), hz = hello.u16(12)
            if hello.u16(6) == 513 { h264 = AgentH264() }
            guard hello.starts(with:"HAV2".utf8), hello.u16(4) == 16, hello.u16(6) == 256 || h264 != nil,
                  (1...1920).contains(w), (1...1080).contains(h),
                  (1...240).contains(hz), hello.u16(14) == 0 else { throw Self.invalid }
            maxWidth = w
            maxHeight = h
            fps = hz
        }
    }

    mutating func next(verify: Bool) throws -> CGRect? {
        recoveryStart = nil
        while true {
            let damage = try readRecord(verify:verify)
            if damage != .null { return damage }
        }
    }

    private mutating func recover() throws -> CGRect {
        guard let requestIDR else { throw Self.invalid }
        let now = CACurrentMediaTime()
        if waitingSince == nil || now-requestedAt >= 0.25 {
            if waitingSince == nil {
                waitingSince = now
                h264 = AgentH264()
            }
            try requestIDR()
            requests += 1
            requestedAt = now
        }
        return .null
    }

    private mutating func readRecord(verify: Bool) throws -> CGRect? {
        let length = fps == nil ? 20 : 48
        var data = prefix
        prefix = Data()
        data.append(try read(length-data.count))
        if data.isEmpty && serial > 0 && waitingSince == nil { return nil }
        guard data.count == length, serial < .max else { throw Self.invalid }
        let expected = serial+1
        times = .init()
        var damage = CGRect.null
        if fps == nil {
            guard let h = AgentVideoHeader(data,expected:expected) else { throw Self.invalid }
            let patch = try read(h.count)
            guard patch.count == h.count else { throw Self.invalid }
            times.receive = CACurrentMediaTime()
            resize(1280,720)
            apply(patch,offset:0,x:h.x,y:h.y,w:h.w,h:h.h)
            damage = CGRect(x:h.x,y:h.y,width:h.w,height:h.h)
            if verify && !AgentVideo.matchesPattern(pixels,serial:expected) { throw Self.invalid }
        } else {
            let flags = data.u16(6), w = data.u16(10), h = data.u16(12), count = data.u16(14)
            let size = Int(data.field(40,UInt32.self))
            let capture = data.field(24,UInt64.self), encode = data.field(32,UInt64.self)
            let key = flags & 1 != 0, resized = w != width || h != height
            let sequence = data.field(16,UInt64.self)
            let refresh = h264 != nil && flags & 4 != 0
            let feedback = h264 != nil && requestIDR != nil
            let gap = feedback && sequence != (allowDisposableSkip ? lastWire &+ 1 : expected)
            let announced = Int(data.field(44,UInt32.self))
            if flags == 8, feedback, allowDisposableSkip {
                guard !gap, sequence > lastWire, serial != 0, !resized,
                      data.starts(with:"HAV2".utf8), data.u16(4) == 48, data.u16(8) == 513,
                      count == 0, size == 0, announced == 0, encode >= capture else { throw Self.invalid }
                lastWire = sequence
                skippedPictures += 1
                return .null
            }
            let rateChange = adaptive && feedback && key && [120,60,30].contains(announced)
                && announced <= (tier ?? fps ?? 0)
            guard data.starts(with:"HAV2".utf8), data.u16(4) == 48, flags <= 7,
                  data.u16(8) == (h264 == nil ? 256 : 513), (1...maxWidth).contains(w), (1...maxHeight).contains(h),
                  refresh ? (sequence == serial && serial > 0 && (!refreshed || pairedRefresh) && !resized && lastWire == serial)
                          : (feedback ? sequence > lastWire : sequence == expected), encode >= capture,
                  announced == 0 || rateChange, !resized || key || feedback,
                  gap || (flags & 2 != 0) == (resized && serial != 0) || (feedback && resized && !key),
                  flags & 4 == 0 || key else { throw Self.invalid }
            if h264 != nil {
                guard count == 0, size > 0, size <= 16*1024*1024, w%2 == 0, h%2 == 0 else { throw Self.invalid }
            } else {
                guard (1...64).contains(count), size >= count*12, size <= w*h*4+count*8 else { throw Self.invalid }
            }
            let body = try read(size)
            guard body.count == size else { throw Self.invalid }
            times.capture = Double(capture)/1e9
            times.encode = Double(encode)/1e9
            times.receive = CACurrentMediaTime()
            if let h264 {
                lastWire = sequence
                if !key && (gap || waitingSince != nil || resized) { return try recover() }
                let decoded: CVPixelBuffer
                do {
                    decoded = try h264.decode(body,key:key,width:w,height:h)
                    guard !verify || AgentH264.verify(decoded,serial:sequence) else { throw Self.invalid }
                } catch {
                    rejectedPictures += 1
                    return try recover()
                }
                times.decode = CACurrentMediaTime()
                refreshed = refresh
                if refresh { refreshes += 1 }
                if rateChange { tier = announced }
                times.tier = tier
                recoveryStart = waitingSince
                waitingSince = nil
                image = decoded
                width = w
                height = h
                serial = sequence
                return CGRect(x:0,y:0,width:w,height:h)
            }
            var pos = 0
            resize(w,h)
            for _ in 0..<count {
                guard pos+8 <= size else { throw Self.invalid }
                let x = body.u16(pos), y = body.u16(pos+2)
                let rw = body.u16(pos+4), rh = body.u16(pos+6)
                pos += 8
                guard rw > 0, rh > 0, x+rw <= w, y+rh <= h, pos+rw*rh*4 <= size,
                      !key || (count == 1 && rw == w && rh == h) else { throw Self.invalid }
                apply(body,offset:pos,x:x,y:y,w:rw,h:rh)
                damage = damage.union(CGRect(x:x,y:y,width:rw,height:rh))
                pos += rw*rh*4
            }
            guard pos == size else { throw Self.invalid }
            if verify {
                guard w >= 192, h >= 96 else { throw Self.invalid }
                var id: UInt32 = 0
                let ok = pixels.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Bool in
                    let offset = (64*w+64)*4
                    return hb_marker_read((p.baseAddress!+offset).assumingMemoryBound(to:UInt8.self),
                                          p.count-offset,w*4,&id)
                }
                guard ok && id == UInt32(truncatingIfNeeded:expected) else { throw Self.invalid }
            }
        }
        serial = expected
        times.decode = CACurrentMediaTime()
        return damage
    }

    private mutating func resize(_ w: Int, _ h: Int) {
        if width != w || height != h {
            width = w
            height = h
            pixels = Data(count:w*h*4)
        }
    }
    private mutating func apply(_ data: Data, offset: Int, x: Int, y: Int, w: Int, h: Int) {
        let stride = width*4
        pixels.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                for row in 0..<h {
                    memcpy(dst.baseAddress!+(y+row)*stride+x*4,src.baseAddress!+offset+row*w*4,w*4)
                }
            }
        }
    }
}
