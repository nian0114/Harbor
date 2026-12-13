import Foundation
import VideoToolbox
import CHarbor

/// Owned by one stream reader. Decode synchronously off the UI thread.
final class AgentH264 {
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    private let invalid = CocoaError(.fileReadCorruptFile)
    deinit { if let session { VTDecompressionSessionInvalidate(session) } }

    func decode(_ data: Data, key: Bool, width: Int, height: Int) throws -> CVPixelBuffer {
        try data.withUnsafeBytes { bytes in
            var packet = hb_vt_packet()
            guard hb_vt_parse_annexb(bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,&packet)
                else { throw invalid }
            defer { free(packet.data) }
            guard packet.picture, packet.idr == key else { throw invalid }
            if key {
                guard let sps = packet.sps, let pps = packet.pps else { throw invalid }
                var next: CMVideoFormatDescription?
                guard CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator:nil,
                    parameterSetCount:2,parameterSetPointers:[sps,pps],
                    parameterSetSizes:[packet.sps_size,packet.pps_size],nalUnitHeaderLength:4,
                    formatDescriptionOut:&next) == 0, let next,
                    next.dimensions.width == width, next.dimensions.height == height else { throw invalid }
                if format != next {
                    let full = CMFormatDescriptionGetExtension(next,extensionKey:kCMFormatDescriptionExtension_FullRangeVideo) as? Bool
                    let outputFormat = full == true ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange :
                        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    let attributes: [CFString:Any] = [
                        kCVPixelBufferPixelFormatTypeKey:outputFormat,
                        kCVPixelBufferMetalCompatibilityKey:true, kCVPixelBufferIOSurfacePropertiesKey:[:]]
                    var replacement: VTDecompressionSession?
                    let spec = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:true]
                    guard VTDecompressionSessionCreate(allocator:nil,formatDescription:next,
                        decoderSpecification:spec as CFDictionary,imageBufferAttributes:attributes as CFDictionary,
                        outputCallback:nil,decompressionSessionOut:&replacement) == 0 else { throw invalid }
                    if let session { VTDecompressionSessionInvalidate(session) }
                    session = replacement
                    pixelFormat = outputFormat
                    format = next
                }
            } else if packet.sps != nil || packet.pps != nil { throw invalid }
            var block: CMBlockBuffer?
            var sample: CMSampleBuffer?
            guard let session, let format, format.dimensions.width == width, format.dimensions.height == height,
                CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:packet.size,
                    blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:packet.size,
                    flags:0,blockBufferOut:&block) == 0, let block,
                CMBlockBufferReplaceDataBytes(with:packet.data,blockBuffer:block,
                    offsetIntoDestination:0,dataLength:packet.size) == 0,
                CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,
                    sampleCount:1,sampleTimingEntryCount:0,sampleTimingArray:nil,sampleSizeEntryCount:1,
                    sampleSizeArray:[packet.size],sampleBufferOut:&sample) == 0, let sample else { throw invalid }
            var output: CVPixelBuffer?
            let status = VTDecompressionSessionDecodeFrame(session,sampleBuffer:sample,flags:[],
                infoFlagsOut:nil) { status,_,image,_,_ in
                    if status == 0 { output = image }
                }
            guard status == 0, let output, CVPixelBufferGetIOSurface(output) != nil,
                  CVPixelBufferGetWidth(output) == width, CVPixelBufferGetHeight(output) == height,
                  CVPixelBufferGetPixelFormatType(output) == pixelFormat
                else { throw invalid }
            return output
        }
    }

    static func verify(_ image: CVPixelBuffer, serial: UInt64) -> Bool {
        marker(image) == UInt32(truncatingIfNeeded:serial)
    }

    static func marker(_ image: CVPixelBuffer) -> UInt32? {
        guard CVPixelBufferGetWidth(image) >= 192, CVPixelBufferGetHeight(image) >= 96,
              CVPixelBufferLockBaseAddress(image,.readOnly) == 0 else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image,.readOnly) }
        guard let y = CVPixelBufferGetBaseAddressOfPlane(image,0)?.assumingMemoryBound(to:UInt8.self)
            else { return nil }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image,0)
        var marker = [UInt8](repeating:0,count:128*32*4)
        for row in 0..<32 {
            for x in 0..<128 { marker[(row*128+x)*4+1] = y[(64+row)*stride+64+x] }
        }
        var id: UInt32 = 0
        return hb_marker_read(marker,marker.count,512,&id) ? id : nil
    }
}
