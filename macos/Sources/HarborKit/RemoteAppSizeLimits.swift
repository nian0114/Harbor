import Foundation
import CoreGraphics

/// RAIL dimensions are physical pixels. Zero maxima mean unspecified, not a
/// zero-sized window. Maximize geometry is separate from drag track bounds.
public struct RemoteAppSizeLimits: Decodable, Equatable {
    public let maxWidth, maxHeight, maxX, maxY: Int
    public let minTrackWidth, minTrackHeight, maxTrackWidth, maxTrackHeight: Int
    public var isValid: Bool {
        [maxWidth,maxHeight,minTrackWidth,minTrackHeight,maxTrackWidth,maxTrackHeight].allSatisfy { (0...32767).contains($0) }
            && [maxX,maxY].allSatisfy { (-32768...32767).contains($0) }
            && (maxTrackWidth == 0 || minTrackWidth <= maxTrackWidth)
            && (maxTrackHeight == 0 || minTrackHeight <= maxTrackHeight)
    }
    public var minimum: CGSize { CGSize(width:max(1,minTrackWidth),height:max(1,minTrackHeight)) }
    public var maximum: CGSize { CGSize(width:maxTrackWidth == 0 ? 65535 : maxTrackWidth,height:maxTrackHeight == 0 ? 65535 : maxTrackHeight) }
    public func permits(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= minimum.width && size.height >= minimum.height
            && size.width <= maximum.width && size.height <= maximum.height
    }
    /// New limits constrain a resized axis. Keeping a peer's existing dimension
    /// must not prevent moving or resizing just the other axis.
    public func permitsResize(from original: CGSize, to size: CGSize) -> Bool {
        guard [original.width,original.height,size.width,size.height].allSatisfy({ $0.isFinite && $0 >= 1 }) else { return false }
        return (size.width == original.width || (size.width >= minimum.width && size.width <= maximum.width))
            && (size.height == original.height || (size.height >= minimum.height && size.height <= maximum.height))
    }
}
