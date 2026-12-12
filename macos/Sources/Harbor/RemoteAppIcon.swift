import AppKit
import CHarbor
import ImageIO

/// Own the decoded bytes after Core clears the event. Icons use straight BGRA
/// alpha, unlike the opaque shared desktop framebuffer.
struct RemoteAppIcon {
    let image: NSImage
    let pixels: CGImage
    init?(png: Data) {
        guard png.count <= 262144, png.starts(with:[137,80,78,71,13,10,26,10]),
              let source = CGImageSourceCreateWithData(png as CFData,nil),
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (16...256).contains(width), width == height,
              let decoded = CGImageSourceCreateImageAtIndex(source,0,nil),
              decoded.width == width, decoded.height == height else { return nil }
        pixels = decoded
        image = NSImage(cgImage:decoded,size:NSSize(width:20,height:20))
    }
    func writeICNS(to url: URL) throws {
        let sizes = [16,32,64,128,256]
        guard let output = CGImageDestinationCreateWithURL(url as CFURL,"com.apple.icns" as CFString,sizes.count,nil),
              let space = CGColorSpace(name:CGColorSpace.sRGB) else { throw CocoaError(.fileWriteUnknown) }
        for size in sizes {
            guard let context = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,
                                          space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw CocoaError(.fileWriteUnknown) }
            let side = CGFloat(size)
            let scale = side / CGFloat(max(pixels.width,pixels.height))
            let w = CGFloat(pixels.width)*scale, h = CGFloat(pixels.height)*scale
            context.interpolationQuality = .high
            context.draw(pixels,in:CGRect(x:(side-w)/2,y:(side-h)/2,width:w,height:h))
            guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            // ICNS stores 64 px as the 32 pt Retina variant.
            let dpi = size == 64 ? 144 : 72
            CGImageDestinationAddImage(output,image,[kCGImagePropertyDPIWidth:dpi,kCGImagePropertyDPIHeight:dpi] as CFDictionary)
        }
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    }
    init?(_ event: hb_rd_event) {
        guard event.type == HB_RD_EV_RAIL, event.code == Int32(HB_RD_RAIL_WINDOW_ICON.rawValue),
              (1...256).contains(event.w), (1...256).contains(event.h), let bytes = event.px,
              let space = CGColorSpace(name:CGColorSpace.sRGB) else { return nil }
        let width = Int(event.w), height = Int(event.h)
        let data = Data(bytes:bytes,count:width*height*4)
        guard let provider = CGDataProvider(data:data as CFData),
              let pixels = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                space:space,bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.first.rawValue)],
                provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
        self.pixels = pixels; image = NSImage(cgImage:pixels,size:NSSize(width:width,height:height))
        image.isTemplate = false
    }
}
