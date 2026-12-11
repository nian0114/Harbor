import Foundation
import CoreGraphics

/// One shared destination inlet and lower trunk per return target. Branches
/// keep their source identity for hit testing and reconnect/delete operations.
public enum CollaborationReturns {
    public struct Node {
        public let id:UUID,rect:CGRect,outgoing:CGPoint,incoming:CGPoint,target:UUID?
        public init(id:UUID,rect:CGRect,outgoing:CGPoint,incoming:CGPoint,target:UUID?) {
            self.id=id;self.rect=rect;self.outgoing=outgoing;self.incoming=incoming;self.target=target
        }
    }
    public struct Group {
        public let target:UUID,branches:[UUID:[CGPoint]],inlet:[CGPoint],trunk:[CGPoint],lane:CGFloat
        public var labelRect:CGRect { .init(x:trunk[0].x,y:lane+7,width:240,height:20) }
        public var junctions:[CGPoint] {
            let candidates=branches.values.compactMap(\.last)+[inlet[0]]
            // A bend at either end has degree two, so it is not a junction.
            var seen=Set<CGFloat>()
            return candidates.filter { $0.x>trunk[0].x && $0.x<trunk[1].x && seen.insert($0.x).inserted }.sorted { $0.x<$1.x }
        }
        public func path(from source:UUID)->[CGPoint] {
            guard let branch=branches[source] else { return [] }
            return CollaborationRouter.compact(branch+[inlet[0]]+inlet)
        }
    }
    public static func layout(_ nodes:[Node])->[Group] {
        guard !nodes.isEmpty,nodes.count<=64,Set(nodes.map(\.id)).count==nodes.count,
              nodes.allSatisfy({ !$0.rect.isNull && !$0.rect.isInfinite && !$0.rect.isEmpty && [$0.rect.minX,$0.rect.maxX,$0.rect.minY,$0.rect.maxY,$0.outgoing.x,$0.outgoing.y,$0.incoming.x,$0.incoming.y].allSatisfy(\.isFinite) }) else { return [] }
        let byID=Dictionary(uniqueKeysWithValues:nodes.map { ($0.id,$0) })
        let sources=Dictionary(grouping:nodes.filter { $0.target.flatMap { byID[$0] } != nil },by:{ $0.target! })
        func span(_ target:UUID)->CGFloat { (sources[target] ?? []).map { abs($0.rect.midX-byID[target]!.rect.midX) }.max() ?? 0 }
        let targets=sources.keys.sorted { span($0)==span($1) ? $0.uuidString<$1.uuidString : span($0)<span($1) }
        let floor=nodes.map(\.rect.maxY).max() ?? 0
        return targets.enumerated().map { index,id in
            let target=byID[id]!,lane=floor+48+CGFloat(index)*36
            var inlet:[CGPoint]?
            for clearance in [CGFloat(12),4,0] {
                let end=CGPoint(x:target.rect.minX-(clearance==0 ? 0 : clearance+8),y:target.incoming.y)
                let start=CGPoint(x:end.x,y:lane)
                if var path=CollaborationRouter.route(from:start,to:end,obstacles:nodes.map { $0.rect.insetBy(dx:-clearance,dy:-clearance) }) {
                    // A horizontal first leg belongs to the common trunk.
                    while path.count>1 && path[1].y==lane { path.removeFirst() }
                    path=CollaborationRouter.compact(path+[target.incoming]);inlet=path;break
                }
            }
            let entry=CGPoint(x:target.incoming.x-22,y:lane)
            let resolved=inlet ?? [entry,.init(x:entry.x,y:target.incoming.y),target.incoming]
            var branches=[UUID:[CGPoint]]()
            for source in sources[id] ?? [] {
                var branch:[CGPoint]?
                for clearance in [CGFloat(12),4,0] {
                    let start=CGPoint(x:source.outgoing.x,y:source.rect.maxY+(clearance==0 ? 0 : clearance+8))
                    let join=CGPoint(x:start.x,y:lane)
                    if var path=CollaborationRouter.route(from:start,to:join,obstacles:nodes.map { $0.rect.insetBy(dx:-clearance,dy:-clearance) }) {
                        // Join at the first actual arrival on the trunk lane.
                        while path.count>1 && path[path.count-2].y==lane { path.removeLast() }
                        branch=CollaborationRouter.compact([source.outgoing]+path);break
                    }
                }
                branches[source.id]=branch ?? [source.outgoing,.init(x:source.outgoing.x,y:lane)]
            }
            let xs=branches.values.compactMap { $0.last?.x }+[resolved[0].x]
            return Group(target:id,branches:branches,inlet:resolved,trunk:[.init(x:xs.min()!,y:lane),.init(x:xs.max()!,y:lane)],lane:lane)
        }
    }
}
