import AppKit
import CHarbor

/// Own the decoded bytes after Core clears the event. Icons use straight BGRA
/// alpha, unlike the opaque shared desktop framebuffer.
struct RemoteAppIcon {
    let image: NSImage
    let pixels: CGImage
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
