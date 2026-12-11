import Foundation
import CoreGraphics
import XCTest
@testable import HarborKit

final class CollaborationRouterTests:XCTestCase {
    private func check(_ points:[CGPoint]?,from start:CGPoint,to end:CGPoint,obstacles:[CGRect],file:StaticString=#filePath,line:UInt=#line) throws -> [CGPoint] {
        let path=try XCTUnwrap(points,file:file,line:line)
        XCTAssertEqual(path.first,start,file:file,line:line);XCTAssertEqual(path.last,end,file:file,line:line)
        for (a,b) in zip(path,path.dropFirst()) {
            XCTAssertTrue(a.x==b.x || a.y==b.y,file:file,line:line);XCTAssertNotEqual(a,b,file:file,line:line)
            // Independent dense sampling verifies all actual route segments,
            // including the lanes around fixtures, rather than a chosen bend.
            let count=max(1,Int(ceil(hypot(a.x-b.x,a.y-b.y))))
            for i in 0...count {
                let t=CGFloat(i)/CGFloat(count),point=CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
                XCTAssertFalse(obstacles.contains { $0.insetBy(dx:0.001,dy:0.001).contains(point) },"Crossed an obstacle at \(point)",file:file,line:line)
            }
        }
        return path
    }
    func testClearPreferredLaneIsStableAndRedundantPointsAreRemoved() throws {
        let a=CGPoint(x:0,y:20),b=CGPoint(x:300,y:100)
        let preferred=[a,CGPoint(x:150,y:20),CGPoint(x:150,y:100),b]
        XCTAssertEqual(try check(CollaborationRouter.route(from:a,to:b,obstacles:[],preferred:preferred),from:a,to:b,obstacles:[]),preferred)
        XCTAssertEqual(CollaborationRouter.compact([a,a,.init(x:100,y:20),.init(x:200,y:20),.init(x:100,y:20)]),[a,.init(x:200,y:20),.init(x:100,y:20)],"A reversal cannot be simplified into another route")
    }
    func testBlockedPreferredLaneRoutesAroundMultipleStaggeredRectanglesDeterministically() throws {
        let a=CGPoint(x:0,y:0),b=CGPoint(x:800,y:0)
        let obstacles=[CGRect(x:100,y:-100,width:100,height:280),CGRect(x:320,y:-250,width:100,height:270),CGRect(x:540,y:-100,width:100,height:280)]
        let path=try check(CollaborationRouter.route(from:a,to:b,obstacles:obstacles,preferred:[a,b]),from:a,to:b,obstacles:obstacles)
        XCTAssertGreaterThan(path.count,2)
        XCTAssertEqual(CollaborationRouter.route(from:a,to:b,obstacles:obstacles.reversed()),path,"Obstacle ordering must not change tie-breaking")
    }
    func testBackwardsVerticalAndNarrowGapRoutesUseTheSameGeometry() throws {
        let obstacles=[CGRect(x:-200,y:-200,width:400,height:180),CGRect(x:-200,y:20,width:400,height:180)]
        for (a,b) in [(CGPoint(x:400,y:0),CGPoint(x:-400,y:0)),(.init(x:0,y:-400),.init(x:0,y:400)),(.init(x:-400,y:300),.init(x:400,y:-300))] {
            _=try check(CollaborationRouter.route(from:a,to:b,obstacles:obstacles),from:a,to:b,obstacles:obstacles)
        }
    }
    func testOverlappingObstaclesAreRoutedAsTheirUnionAndCoveredEndpointsFail() throws {
        let obstacles=[CGRect(x:50,y:-100,width:200,height:150),CGRect(x:150,y:-50,width:200,height:150)]
        let a=CGPoint(x:0,y:0),b=CGPoint(x:400,y:0)
        _=try check(CollaborationRouter.route(from:a,to:b,obstacles:obstacles),from:a,to:b,obstacles:obstacles)
        XCTAssertNil(CollaborationRouter.route(from:.init(x:100,y:0),to:b,obstacles:obstacles))
        XCTAssertNil(CollaborationRouter.route(from:a,to:b,obstacles:[CGRect](repeating:obstacles[0],count:65)))
        XCTAssertNil(CollaborationRouter.route(from:a,to:.init(x:CGFloat.nan,y:0),obstacles:[]))
    }
    func testMaximumWorkCountStaysBoundedAndTranslationPreservesTheRoute() throws {
        let obstacles=(0..<64).map { i in CGRect(x:CGFloat(i%8)*100,y:CGFloat(i/8)*100,width:60,height:60) }
        let a=CGPoint(x:-40,y:30),b=CGPoint(x:800,y:730)
        let path=try check(CollaborationRouter.route(from:a,to:b,obstacles:obstacles),from:a,to:b,obstacles:obstacles)
        let offset=CGPoint(x:-1200,y:250)
        let shifted=CollaborationRouter.route(from:.init(x:a.x+offset.x,y:a.y+offset.y),to:.init(x:b.x+offset.x,y:b.y+offset.y),obstacles:obstacles.map { $0.offsetBy(dx:offset.x,dy:offset.y) })
        XCTAssertEqual(shifted,path.map { CGPoint(x:$0.x+offset.x,y:$0.y+offset.y) })
    }
}
