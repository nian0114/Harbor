import Foundation
import CoreGraphics

/// A complete Core RAIL snapshot. ID must always be paired with the event's
/// generation and owning session; neither titles nor IDs alone are identities.
public struct RemoteAppWindowState: Decodable, Equatable {
    public let id, owner, style, extendedStyle: UInt32
    private let ownerGeneration: String?
    public var ownerInstanceGeneration: UInt64 { ownerGeneration.flatMap(UInt64.init) ?? 0 }
    public var isEnabled: Bool { style & 0x08000000 == 0 } // WS_DISABLED
    public var permitsActivation: Bool { isEnabled && extendedStyle & 0x08000000 == 0 } // WS_EX_NOACTIVATE
    public let show: Int
    public let title: String
    public let x, y, width, height: Int
    public let clientX, clientY, clientWidth, clientHeight: Int
    public let clientDeltaX, clientDeltaY, visibleX, visibleY: Int
    public let rectsKnown, visibilityKnown, clientOffsetKnown: Bool
    public let rects, visibility: [[Int]]
    public let minmax: RemoteAppSizeLimits?

    public static func decode(_ data: Data, id: UInt32) -> Self? {
        guard data.count <= 128*1024 else { return nil }
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let value = try? decoder.decode(Self.self,from:data), value.id == id, id != 0,
              (0...11).contains(value.show), (0...32768).contains(value.width), (0...32768).contains(value.height),
              (0...32768).contains(value.clientWidth), (0...32768).contains(value.clientHeight),
              [value.x,value.y,value.clientX,value.clientY,value.clientDeltaX,value.clientDeltaY,value.visibleX,value.visibleY].allSatisfy({ (-1_000_000...1_000_000).contains($0) }),
              value.title.utf8.count <= 8192, !value.title.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }),
              [value.rects,value.visibility].allSatisfy({ list in
                  list.count <= 256 && list.allSatisfy { r in
                      r.count == 4 && r.allSatisfy { (0...65535).contains($0) } && r[2] >= r[0] && r[3] >= r[1]
                  }
              }) else { return nil }
        guard value.minmax?.isValid != false else { return nil }
        if let text = value.ownerGeneration {
            guard let generation = UInt64(text), String(generation) == text else { return nil }
        }
        return value
    }
    public var frame: CGRect { CGRect(x:x,y:y,width:width,height:height) }
    public var isShown: Bool { width > 0 && height > 0 && ![0,2,6,7,11].contains(show) }

    /// Window-local, top-first rectangles. Visibility is relative to the RAIL
    /// visible origin, not necessarily the window/client origin. Until an
    /// explicit visibility order arrives, leave the surface empty rather than
    /// exposing unrelated pixels from the hidden server desktop.
    public func paintRegions(framebuffer: CGSize, independent: Bool = false) -> [CGRect] {
        guard isShown, independent || visibilityKnown else { return [] }
        let local = CGRect(x:0,y:0,width:width,height:height)
        func rect(_ r: [Int]) -> CGRect { CGRect(x:r[0],y:r[1],width:r[2]-r[0],height:r[3]-r[1]) }
        let shapes = rectsKnown ? rects.map(rect) : [local]
        // An independent GFX surface has no pixels from overlapping windows.
        if independent { return shapes.map { $0.intersection(local) }.filter { !$0.isEmpty } }
        let available = CGRect(origin:.zero,size:framebuffer).offsetBy(dx:-CGFloat(x),dy:-CGFloat(y)).intersection(local)
        guard !available.isEmpty, !available.isNull else { return [] }
        // Omitted client offsets are not an actual origin at (0,0).
        let originX = clientOffsetKnown ? clientX-clientDeltaX : x
        let originY = clientOffsetKnown ? clientY-clientDeltaY : y
        let dx = CGFloat(visibleX-originX), dy = CGFloat(visibleY-originY)
        var result: [CGRect] = []
        for visible in visibility {
            let area = rect(visible).offsetBy(dx:dx,dy:dy).intersection(available)
            guard !area.isEmpty, !area.isNull else { continue }
            for shape in shapes {
                let r = area.intersection(shape)
                if !r.isEmpty, !r.isNull { result.append(r) }
                // Bound work for pathological region intersections.
                if result.count > 4096 { return [] }
            }
        }
        return result
    }
}
