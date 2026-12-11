import Foundation
import CoreGraphics

/// Rectilinear routing in world coordinates. Rectangle boundaries are usable
/// lanes; their interiors are not. Callers add clearance and endpoint stubs.
public enum CollaborationRouter {
    public static func route(from start:CGPoint,to end:CGPoint,obstacles:[CGRect],preferred:[CGPoint]=[]) -> [CGPoint]? {
        guard obstacles.count<=64,[start.x,start.y,end.x,end.y].allSatisfy(\.isFinite),
              obstacles.allSatisfy({ !$0.isNull && !$0.isInfinite && !$0.isEmpty && [$0.minX,$0.maxX,$0.minY,$0.maxY].allSatisfy(\.isFinite) }) else { return nil }
        func clear(_ a:CGPoint,_ b:CGPoint)->Bool {
            if a.y==b.y {
                return !obstacles.contains { a.y>$0.minY && a.y<$0.maxY && max(a.x,b.x)>$0.minX && min(a.x,b.x)<$0.maxX }
            }
            if a.x==b.x {
                return !obstacles.contains { a.x>$0.minX && a.x<$0.maxX && max(a.y,b.y)>$0.minY && min(a.y,b.y)<$0.maxY }
            }
            return false
        }
        guard clear(start,start),clear(end,end) else { return nil }
        if start==end { return [start] }
        if preferred.first==start,preferred.last==end,zip(preferred,preferred.dropFirst()).allSatisfy({ clear($0.0,$0.1) }) { return compact(preferred) }
        if clear(start,end) { return [start,end] }

        // A Hanan grid includes every obstacle boundary and both endpoints.
        // A* explores it lazily; the graph has at most 130 * 130 * 3 states.
        let xs=Array(Set([start.x,end.x]+obstacles.flatMap { [$0.minX,$0.maxX] })).sorted()
        let ys=Array(Set([start.y,end.y]+obstacles.flatMap { [$0.minY,$0.maxY] })).sorted()
        let width=xs.count,height=ys.count
        func node(_ p:CGPoint)->Int { ys.firstIndex(of:p.y)!*width+xs.firstIndex(of:p.x)! }
        func point(_ n:Int)->CGPoint { .init(x:xs[n%width],y:ys[n/width]) }
        func estimate(_ p:CGPoint)->CGFloat { abs(p.x-end.x)+abs(p.y-end.y) }
        let first=node(start)*3,target=node(end)
        var cost=[CGFloat](repeating:.infinity,count:width*height*3),previous=[Int](repeating:-1,count:width*height*3)
        var queue=Heap();cost[first]=0;queue.push(.init(state:first,cost:0,total:estimate(start)))
        while let current=queue.pop() {
            guard current.cost==cost[current.state] else { continue }
            let n=current.state/3,axis=current.state%3,a=point(n)
            if n==target {
                var states=[Int](),state=current.state
                while state != -1 { states.append(state/3);state=previous[state] }
                return compact(states.reversed().map(point))
            }
            let x=n%width,y=n/width
            let neighbors=[x>0 ? n-1 : -1,x+1<width ? n+1 : -1,y>0 ? n-width : -1,y+1<height ? n+width : -1]
            for next in neighbors where next>=0 {
                let b=point(next);guard clear(a,b) else { continue }
                let direction=a.y==b.y ? 1 : 2,state=next*3+direction
                let value=current.cost+abs(a.x-b.x)+abs(a.y-b.y)+(axis != 0 && axis != direction ? 18 : 0)
                guard value<cost[state] else { continue }
                cost[state]=value;previous[state]=current.state;queue.push(.init(state:state,cost:value,total:value+estimate(b)))
            }
        }
        return nil
    }
    public static func compact(_ input:[CGPoint])->[CGPoint] {
        var points=[CGPoint]()
        for point in input {
            if point==points.last { continue }
            if points.count>=2 {
                let a=points[points.count-2],b=points[points.count-1]
                if (a.x==b.x && b.x==point.x && (b.y-a.y)*(point.y-b.y)>=0) ||
                   (a.y==b.y && b.y==point.y && (b.x-a.x)*(point.x-b.x)>=0) { points.removeLast() }
            }
            points.append(point)
        }
        return points
    }
    private struct Step {
        let state:Int,cost:CGFloat,total:CGFloat
        func precedes(_ other:Self)->Bool { total<other.total || (total==other.total && (cost<other.cost || (cost==other.cost && state<other.state))) }
    }
    private struct Heap {
        var values=[Step]()
        mutating func push(_ value:Step) {
            values.append(value);var i=values.count-1
            while i>0 { let parent=(i-1)/2;guard values[i].precedes(values[parent]) else { break };values.swapAt(i,parent);i=parent }
        }
        mutating func pop()->Step? {
            guard let first=values.first else { return nil };let last=values.removeLast();guard !values.isEmpty else { return first };values[0]=last
            var i=0
            while i*2+1<values.count {
                let left=i*2+1,right=left+1,child=right<values.count && values[right].precedes(values[left]) ? right : left
                guard values[child].precedes(values[i]) else { break };values.swapAt(i,child);i=child
            }
            return first
        }
    }
}
