import Foundation

/// The framebuffer uses physical pixels; RDP separately receives the desktop
/// UI scale. VNC negotiates framebuffer dimensions only, without RDP DPI hints.
public struct RemoteDesktopLayout:Equatable {
    public let width,height,desktopScale,deviceScale:Int
    public init(settings:RemoteDesktopSettings,width:Double,height:Double,backingScale:Double,rdp:Bool) {
        let scale = rdp && backingScale.isFinite ? min(5,max(1,backingScale)) : 1
        desktopScale = Int((scale*100).rounded())
        // MS-RDPEDISP permits only these three device-scale values.
        deviceScale = scale >= 1.6 ? 180 : scale >= 1.2 ? 140 : 100
        func bounded(_ value:Double,maximum:Int) -> Int {
            guard value.isFinite else { return 200 }
            return Int(min(Double(maximum),max(200,value)))
        }
        let pixels = settings.resolution == "auto" && rdp ? scale : 1
        let dimensions = settings.dimensions(width:bounded(width*pixels,maximum:5120),height:bounded(height*pixels,maximum:2880))
        self.width = dimensions.0; self.height = dimensions.1
    }
}
