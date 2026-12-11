import Foundation
import CoreGraphics

public struct CollaborationViewport:Equatable {
    public private(set) var zoom:CGFloat = 1
    public var pan:CGPoint = .zero
    public init() {}
    public func screen(_ world:CGPoint) -> CGPoint { .init(x:world.x*zoom+pan.x,y:world.y*zoom+pan.y) }
    public func world(_ screen:CGPoint) -> CGPoint { .init(x:(screen.x-pan.x)/zoom,y:(screen.y-pan.y)/zoom) }
    public mutating func scale(_ factor:CGFloat,around anchor:CGPoint) {
        guard factor.isFinite,factor > 0 else { return }
        let point = world(anchor); zoom = min(1.8,max(0.22,zoom*factor))
        pan = .init(x:anchor.x-point.x*zoom,y:anchor.y-point.y*zoom)
    }
    public mutating func fit(_ content:CGRect,in viewport:CGSize,padding:CGFloat = 36) {
        guard viewport.width > 0,viewport.height > 0 else { return }
        guard !content.isNull,!content.isEmpty else { zoom = 1; pan = .init(x:viewport.width/2,y:viewport.height/2); return }
        zoom = min(1,max(0.22,min(max(1,viewport.width-2*padding)/content.width,max(1,viewport.height-2*padding)/content.height)))
        pan = .init(x:viewport.width/2-content.midX*zoom,y:viewport.height/2-content.midY*zoom)
    }
}
