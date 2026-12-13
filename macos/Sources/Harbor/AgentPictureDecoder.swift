import Foundation
import CoreVideo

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

    func decode(_ record: Data, serial: UInt64) throws -> (CVPixelBuffer,FramePacingStats.Times) {
        if decoder == nil { decoder = try AgentRawDecoder(read:input.read) }
        guard record.count > 48, record.count <= 8*1024*1024,
              decoder!.serial + 1 == serial else { throw CocoaError(.fileReadCorruptFile) }
        input.bytes = record
        guard try decoder!.next(verify:false) != nil, input.bytes.isEmpty,
              let image = decoder!.image else { throw CocoaError(.fileReadCorruptFile) }
        return (image,decoder!.times)
    }
}
