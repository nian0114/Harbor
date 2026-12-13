import Foundation
import CoreVideo

struct AgentWindowIdentity: Equatable {
    let session, pid, thread: UInt32
    let handle, created, generation: UInt64
    static let size = 40
    init?(_ data: Data) {
        guard data.count >= Self.size, data.starts(with:"HAW1".utf8) else { return nil }
        func field<T: FixedWidthInteger>(_ offset: Int) -> T {
            data.withUnsafeBytes { T(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:T.self)) }
        }
        session = field(4)
        handle = field(8)
        pid = field(16)
        thread = field(20)
        created = field(24)
        generation = field(32)
        guard session != 0, handle != 0, pid != 0, thread != 0, created != 0, generation != 0 else { return nil }
    }
}

final class AgentPictureDecoder {
    private final class Input {
        // Paired v1 always uses H.264 NV12, at most 1920x1080.
        var bytes = Data([72,65,86,50,16,0,1,2,128,7,56,4,60,0,0,0])
        func read(_ size: Int) throws -> Data {
            guard size <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            defer { bytes.removeFirst(size) }
            return Data(bytes.prefix(size))
        }
    }
    private let input = Input()
    private var decoder: AgentRawDecoder?
    private var lastCapture: UInt64?
    private var lastStream: UInt64 = 0

    func decode(_ record: Data, serial: UInt64, received: Double? = nil) throws -> (CVPixelBuffer,FramePacingStats.Times) {
        if decoder == nil {
            decoder = try AgentRawDecoder(read:input.read)
            decoder?.pairedRefresh = true
        }
        guard record.count > 48, record.count <= 8*1024*1024,
              lastStream < UInt64.max, lastStream + 1 == serial else { throw CocoaError(.fileReadCorruptFile) }
        let capture = record.withUnsafeBytes { UInt64(littleEndian:$0.loadUnaligned(fromByteOffset:24,as:UInt64.self)) }
        let refresh = record[record.startIndex+6] & 4 != 0
        if let lastCapture {
            guard refresh ? capture == lastCapture : capture > lastCapture else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } else if refresh {
            throw CocoaError(.fileReadCorruptFile)
        }
        input.bytes = record
        guard try decoder!.next(verify:false) != nil, input.bytes.isEmpty,
              let image = decoder!.image else { throw CocoaError(.fileReadCorruptFile) }
        lastStream = serial
        lastCapture = capture
        var times = decoder!.times
        // The paired stream can wait for earlier streams and the decoder.
        if let received { times.receive = received }
        return (image,times)
    }
}
