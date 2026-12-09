import Foundation

/// Geometry shared by painting, hit testing and selected-tab reveal. Pinned
/// tabs and controls stay fixed; only session tabs move through the viewport.
public struct TabStripLayout {
    public let bounds: CGRect
    public let rects: [CGRect]
    public let viewport, plus: CGRect
    public let overflow: CGRect?
    public let pinnedCount: Int
    public let offset, maximumOffset: CGFloat

    public init(width: CGFloat, height: CGFloat, idealWidths: [CGFloat], pinnedCount: Int,
                offset: CGFloat, compress: Bool = true) {
        let gap: CGFloat = 6, control: CGFloat = 30
        let width = max(0, width)
        bounds = CGRect(x:0,y:0,width:width,height:max(0,height))
        let count = idealWidths.count
        let pinned = min(count, max(0, pinnedCount))
        self.pinnedCount = pinned
        var widths = idealWidths.map { max(1, $0) }
        let gaps = gap * CGFloat(max(0, count - 1))
        let available = max(0, width - control - gap)
        let pinnedWidth = widths.prefix(pinned).reduce(0, +)
        let flexible = widths.dropFirst(pinned).reduce(0, +)
        if compress, widths.reduce(0, +) + gaps > available, flexible > 0 {
            let factor = max(0, available - pinnedWidth - gaps) / flexible
            for i in pinned..<count { widths[i] = max(84, widths[i] * factor) }
        }
        let total = widths.reduce(0, +) + gaps
        let overflowing = total > available
        let plusX = overflowing ? max(0, width - control) : min(max(0, width - control), total + gap)
        plus = CGRect(x: plusX, y: (height - 30) / 2, width: control, height: 30)
        overflow = overflowing ? CGRect(x: max(0, plusX - gap - control), y: plus.minY,
                                         width: control, height: 30) : nil
        let start = widths.prefix(pinned).reduce(0, +) + gap * CGFloat(pinned)
        let end = overflow.map { max(start, $0.minX - gap) } ?? plusX
        viewport = CGRect(x: start, y: 0, width: max(0, end - start), height: height)
        let sessionWidth = widths.dropFirst(pinned).reduce(0, +) + gap * CGFloat(max(0, count - pinned - 1))
        maximumOffset = overflowing ? max(0, sessionWidth - viewport.width) : 0
        self.offset = min(maximumOffset, max(0, offset))
        var x: CGFloat = 0
        var result: [CGRect] = []
        for (i, itemWidth) in widths.enumerated() {
            result.append(CGRect(x: x - (i < pinned ? 0 : self.offset), y: (height - 34) / 2,
                                 width: itemWidth, height: 34))
            x += itemWidth + gap
        }
        rects = result
    }
    public func offsetRevealing(_ index: Int) -> CGFloat {
        guard index >= pinnedCount, rects.indices.contains(index), maximumOffset > 0 else { return offset }
        let rect = rects[index]
        let change: CGFloat
        if rect.minX < viewport.minX { change = rect.minX - viewport.minX }
        else if rect.maxX > viewport.maxX { change = rect.maxX - viewport.maxX }
        else { change = 0 }
        return min(maximumOffset, max(0, offset + change))
    }
    public func hit(_ point: CGPoint) -> Int? {
        for i in rects.indices {
            if i >= pinnedCount && !viewport.contains(point) { continue }
            if rects[i].contains(point) { return i }
        }
        return nil
    }
    public func isFullyVisible(_ index: Int) -> Bool {
        guard rects.indices.contains(index) else { return false }
        return index < pinnedCount || (rects[index].minX >= viewport.minX - 0.5
                                      && rects[index].maxX <= viewport.maxX + 0.5)
    }
    /// Cross-window drops insert a whole tab; pinned pages and toolbar buttons
    /// cannot become insertion targets. Trailing titlebar space appends.
    public func insertionIndex(at point:CGPoint) -> Int? {
        guard bounds.contains(point),point.x >= viewport.minX,!plus.contains(point),
              overflow?.contains(point) != true else { return nil }
        let visible = rects.indices.filter { $0 >= pinnedCount && rects[$0].intersects(viewport) }
        for index in visible where point.x < rects[index].midX { return index }
        return visible.last.map { $0+1 } ?? pinnedCount
    }
    public func insertionX(at index:Int) -> CGFloat {
        let index = min(rects.count,max(pinnedCount,index))
        let x = index < rects.count ? rects[index].minX-3 : (rects.last?.maxX ?? viewport.minX)+3
        return min(max(viewport.minX,x),max(viewport.minX,viewport.maxX))
    }
}
