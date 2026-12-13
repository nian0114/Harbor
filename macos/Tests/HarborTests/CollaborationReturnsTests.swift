import Foundation
import CoreGraphics
import XCTest
@testable import HarborKit

final class CollaborationReturnsTests:XCTestCase {
    func testOppositeBendsOnlyMergeWhenTheyLeaveTogether() {
        let join = CGPoint(x:50,y:50)
        let end = CGPoint(x:50,y:100)
        let inlet = CGPoint(x:0,y:100)
        let left = [CGPoint(x:10,y:50),join,end]
        let right = [CGPoint(x:90,y:50),join,end]
        func junctions(_ second:[CGPoint]) -> [CGPoint] {
            CollaborationReturns.Group(target:UUID(),branches:[UUID():left,UUID():second],
                inlet:[inlet,.zero],trunk:[inlet,end],lane:100).junctions
        }
        XCTAssertEqual(junctions(right),[join])
        XCTAssertTrue(junctions(left).isEmpty)
        let diverging = [CGPoint(x:90,y:50),join,CGPoint(x:50,y:20),
                         CGPoint(x:20,y:20),CGPoint(x:20,y:100)]
        XCTAssertFalse(junctions(diverging).contains(join))
    }

    func testBranchesArrivingFromBothSidesOfInletMergeOnce() {
        let inlet = CGPoint(x:50,y:100)
        let left = CGPoint(x:10,y:100), right = CGPoint(x:90,y:100)
        let group = CollaborationReturns.Group(target:UUID(),
            branches:[UUID():[CGPoint(x:10,y:10),left],UUID():[CGPoint(x:90,y:10),right]],
            inlet:[inlet,CGPoint(x:50,y:0)],trunk:[left,right],lane:100)
        XCTAssertEqual(group.junctions,[inlet])
    }

    func testBranchesMergeBeforeTheTrunkButCrossingsStayUnmarked() {
        let join = CGPoint(x:50,y:50)
        let end = CGPoint(x:50,y:100)
        let inlet = CGPoint(x:0,y:100)
        let straight = [CGPoint(x:50,y:0),end]
        let turning = [CGPoint(x:80,y:50),join,end]
        let crossing = [CGPoint(x:90,y:30),CGPoint(x:20,y:30),CGPoint(x:20,y:100)]
        let group = CollaborationReturns.Group(target:UUID(),
            branches:[UUID():straight,UUID():turning,UUID():turning,UUID():crossing],
            inlet:[inlet,.zero],trunk:[inlet,end],lane:100)
        XCTAssertEqual(group.junctions,[CGPoint(x:20,y:100),join])
    }
    private func node(_ x:CGFloat,_ y:CGFloat=0,target:UUID?=nil)->CollaborationReturns.Node {
        .init(id:UUID(),rect:.init(x:x,y:y,width:280,height:180),outgoing:.init(x:x+140,y:y+180),incoming:.init(x:x,y:y+90),target:target)
    }
    func testSourcesShareOneInletAndTrunkWithoutLosingTheirOwnEndpoints() throws {
        let target=node(0),a=node(500,target:target.id),b=node(1000,target:target.id),obstacle=node(1000,300)
        let groups=CollaborationReturns.layout([target,a,b,obstacle]),group=try XCTUnwrap(groups.first)
        XCTAssertEqual(groups.count,1);XCTAssertEqual(group.target,target.id);XCTAssertEqual(Set(group.branches.keys),Set([a.id,b.id]))
        XCTAssertGreaterThan(group.lane,obstacle.rect.maxY);XCTAssertEqual(group.inlet.last,target.incoming)
        for source in [a,b] {
            let path=group.path(from:source.id);XCTAssertEqual(path.first,source.outgoing);XCTAssertEqual(path.last,target.incoming)
            XCTAssertEqual(Array(path.suffix(2)),Array(group.inlet.suffix(2)),"All branches use the same actual destination inlet")
            let branch=try XCTUnwrap(group.branches[source.id]);XCTAssertEqual(branch.last?.y,group.lane)
            for (p,q) in zip(branch,branch.dropFirst()) {
                let count=max(1,Int(ceil(hypot(p.x-q.x,p.y-q.y))))
                for step in 0...count {
                    let t=CGFloat(step)/CGFloat(count),point=CGPoint(x:p.x+(q.x-p.x)*t,y:p.y+(q.y-p.y)*t)
                    XCTAssertFalse(obstacle.rect.insetBy(dx:0.01,dy:0.01).contains(point))
                }
            }
        }
        XCTAssertEqual(group.junctions,[.init(x:a.outgoing.x,y:group.lane)],"Trunk bends are not merge points")
        XCTAssertTrue(group.path(from:UUID()).isEmpty)
    }
    func testShortTargetsUseInnerLanesAndOrderingDoesNotDependOnInputOrder() throws {
        let near=node(0),far=node(-1000),a=node(500,target:near.id),b=node(1000,target:far.id)
        let nodes=[a,far,b,near],groups=CollaborationReturns.layout(nodes)
        XCTAssertEqual(groups.map(\.target),[near.id,far.id]);XCTAssertLessThan(groups[0].lane,groups[1].lane)
        let reordered=CollaborationReturns.layout(nodes.reversed())
        XCTAssertEqual(reordered.map(\.target),groups.map(\.target))
        for (a,b) in zip(groups,reordered) { XCTAssertEqual(a.inlet,b.inlet);XCTAssertEqual(a.trunk,b.trunk);XCTAssertEqual(a.branches,b.branches) }
        XCTAssertGreaterThanOrEqual(groups[1].labelRect.minY,groups[0].labelRect.maxY)
    }
    func testSelfReturnAndInvalidReferencesDoNotProduceFalseBranchesOrJunctions() throws {
        let id=UUID(),rect=CGRect(x:0,y:0,width:280,height:180)
        let own=CollaborationReturns.Node(id:id,rect:rect,outgoing:.init(x:140,y:180),incoming:.init(x:0,y:90),target:id)
        let group=try XCTUnwrap(CollaborationReturns.layout([own,node(500,target:UUID())]).first)
        XCTAssertEqual(group.branches.count,1);XCTAssertTrue(group.junctions.isEmpty);XCTAssertEqual(group.path(from:id).first,own.outgoing);XCTAssertEqual(group.path(from:id).last,own.incoming)
        XCTAssertTrue(CollaborationReturns.layout([own,own]).isEmpty)
    }
}
