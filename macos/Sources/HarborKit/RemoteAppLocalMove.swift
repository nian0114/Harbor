import Foundation
import CoreGraphics

public struct RemoteAppMoveOrder: Decodable, Equatable {
    public let start: Bool
    public let type, x, y: Int
    public var keyboard: Bool { type >= 10 }
    public static func decode(_ data: Data) -> Self? {
        guard data.count <= 512, let value = try? JSONDecoder().decode(Self.self,from:data),
              (1...11).contains(value.type), (-32768...32767).contains(value.x), (-32768...32767).contains(value.y) else { return nil }
        return value
    }
}

/// All geometry is top-first physical pixels. AppKit conversion happens only at
/// the boundary. Preview geometry never mutates the last peer window snapshot.
public struct RemoteAppLocalMove {
    public let original: CGRect
    public let order: RemoteAppMoveOrder
    public private(set) var frame: CGRect
    public var limits: RemoteAppSizeLimits?
    private let anchor: CGPoint
    private var keyboardEdges: Int = 0
    private var lastPointer: CGPoint

    public init?(state: RemoteAppWindowState, order: RemoteAppMoveOrder) {
        guard order.start, state.isShown, Self.bounded(state.frame) else { return nil }
        original = state.frame; frame = state.frame; self.order = order; limits = state.minmax
        anchor = order.type == 9 ? CGPoint(x:state.x+order.x,y:state.y+order.y) : CGPoint(x:order.x,y:order.y)
        lastPointer = anchor
    }
    public static func bounded(_ r: CGRect) -> Bool {
        !r.isNull && !r.isInfinite && r.width >= 1 && r.height >= 1 && r.width <= 32768 && r.height <= 32768 &&
            [r.minX,r.minY,r.maxX,r.maxY].allSatisfy { $0.isFinite && $0 >= -32768 && $0 <= 32767 }
    }
    // Edges: left=1, right=2, top=4, bottom=8.
    private var edges: Int {
        switch order.type { case 1:return 1;case 2:return 2;case 3:return 4;case 4:return 5;case 5:return 6;
        case 6:return 8;case 7:return 9;case 8:return 10;case 11:return keyboardEdges;default:return 0 }
    }
    private func resize(_ base: CGRect, dx: CGFloat, dy: CGFloat, edges: Int) -> CGRect? {
        var r = base
        let minimum = limits?.minimum ?? CGSize(width:1,height:1), maximum = limits?.maximum ?? CGSize(width:65535,height:65535)
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat? {
            guard low <= high else { return nil }; return min(high,max(low,value.rounded()))
        }
        if edges & 3 != 0 {
            let left = edges & 1 != 0, high = min(32768,maximum.width,left ? base.maxX+32768 : 32767-base.minX)
            guard let width = clamp(base.width+(left ? -dx : dx),minimum.width,high) else { return nil }
            r.origin.x = left ? base.maxX-width : base.minX; r.size.width = width
        }
        if edges & 12 != 0 {
            let top = edges & 4 != 0, high = min(32768,maximum.height,top ? base.maxY+32768 : 32767-base.minY)
            guard let height = clamp(base.height+(top ? -dy : dy),minimum.height,high) else { return nil }
            r.origin.y = top ? base.maxY-height : base.minY; r.size.height = height
        }
        return Self.bounded(r) ? r : nil
    }
    @discardableResult public mutating func pointer(_ point: CGPoint) -> Bool {
        guard !order.keyboard, point.x.isFinite, point.y.isFinite else { return false }
        lastPointer = point
        let dx = point.x-anchor.x, dy = point.y-anchor.y
        if order.type == 9 {
            frame = CGRect(x:min(32767-original.width,max(-32768,(original.minX+dx).rounded())),
                           y:min(32767-original.height,max(-32768,(original.minY+dy).rounded())),width:original.width,height:original.height)
            return true
        }
        guard let next = resize(original,dx:dx,dy:dy,edges:edges) else { return false }
        frame = next; return true
    }
    @discardableResult public mutating func arrow(dx: Int, dy: Int, step: Int = 1) -> Bool {
        guard order.keyboard, (-1...1).contains(dx), (-1...1).contains(dy), abs(dx)+abs(dy)==1, (1...100).contains(step) else { return false }
        if order.type == 10 {
            frame.origin.x = min(32767-frame.width,max(-32768,frame.minX+CGFloat(dx*step)))
            frame.origin.y = min(32767-frame.height,max(-32768,frame.minY+CGFloat(dy*step)))
            return true
        }
        let direction = dx < 0 ? 1 : dx > 0 ? 2 : dy < 0 ? 4 : 8
        if keyboardEdges == 0 { keyboardEdges = direction; return true }
        // The first arrow selects an edge; an orthogonal arrow adds a corner.
        if dx != 0 && keyboardEdges & 3 == 0 { keyboardEdges |= direction }
        if dy != 0 && keyboardEdges & 12 == 0 { keyboardEdges |= direction }
        guard let next = resize(frame,dx:CGFloat(dx*step),dy:CGFloat(dy*step),edges:edges) else { return false }
        frame = next; return true
    }
    @discardableResult public mutating func refreshLimits(_ limits: RemoteAppSizeLimits?) -> Bool {
        self.limits = limits
        if !order.keyboard { return pointer(lastPointer) }
        guard let next = resize(frame,dx:0,dy:0,edges:edges) else { return false }; frame = next; return true
    }
}
