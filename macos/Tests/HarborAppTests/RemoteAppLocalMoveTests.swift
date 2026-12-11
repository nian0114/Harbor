import Foundation
import HarborKit
import XCTest

final class RemoteAppLocalMoveTests: XCTestCase {
    private func state(_ changes: [String:Any] = [:]) throws -> RemoteAppWindowState {
        var data: [String:Any] = ["id":10,"owner":0,"style":0,"extended_style":0,"show":5,"title":"Move",
            "x":20,"y":40,"width":400,"height":200,"client_x":20,"client_y":40,"client_width":400,"client_height":200,
            "client_delta_x":0,"client_delta_y":0,"visible_x":20,"visible_y":40,"client_offset_known":true,
            "rects_known":false,"visibility_known":true,"rects":[],"visibility":[[0,0,400,200]]]
        data.merge(changes) { _,new in new }
        return try XCTUnwrap(RemoteAppWindowState.decode(JSONSerialization.data(withJSONObject:data),id:10))
    }
    private func order(_ type: Int, x: Int = 0, y: Int = 0) throws -> RemoteAppMoveOrder {
        try XCTUnwrap(RemoteAppMoveOrder.decode(JSONSerialization.data(withJSONObject:["start":true,"type":type,"x":x,"y":y])))
    }
    private var limits: [String:Int] { ["max_width":1600,"max_height":900,"max_x":0,"max_y":0,
        "min_track_width":200,"min_track_height":100,"max_track_width":800,"max_track_height":600] }
    func testEightSizingEdgesPreserveTheirOppositeEdges() throws {
        let expected: [CGRect] = [.init(x:30,y:40,width:390,height:200),.init(x:20,y:40,width:410,height:200),
            .init(x:20,y:60,width:400,height:180),.init(x:30,y:60,width:390,height:180),.init(x:20,y:60,width:410,height:180),
            .init(x:20,y:40,width:400,height:220),.init(x:30,y:40,width:390,height:220),.init(x:20,y:40,width:410,height:220)]
        for type in 1...8 {
            var move = try XCTUnwrap(RemoteAppLocalMove(state:state(),order:order(type)))
            XCTAssertTrue(move.pointer(CGPoint(x:10,y:20))); XCTAssertEqual(move.frame,expected[type-1])
            XCTAssertEqual(move.original,CGRect(x:20,y:40,width:400,height:200))
        }
    }
    func testMoveUsesAWindowRelativePointerAnchorAndKeepsSizeOutsideNewTrackingBounds() throws {
        var mm = limits; mm["min_track_width"]=500
        var move = try XCTUnwrap(RemoteAppLocalMove(state:state(["minmax":mm]),order:order(9,x:7,y:8)))
        XCTAssertTrue(move.pointer(CGPoint(x:37,y:68))); XCTAssertEqual(move.frame,CGRect(x:30,y:60,width:400,height:200))
        XCTAssertTrue(move.pointer(CGPoint(x:1_000_000,y:-1_000_000)))
        XCTAssertEqual(move.frame,CGRect(x:32367,y:-32768,width:400,height:200))
    }
    func testTrackLimitsSignedCoordinatesAndCrossedEdgesStayBounded() throws {
        var move = try XCTUnwrap(RemoteAppLocalMove(state:state(["minmax":limits]),order:order(4)))
        XCTAssertTrue(move.pointer(CGPoint(x:1000,y:1000))); XCTAssertEqual(move.frame,CGRect(x:220,y:140,width:200,height:100))
        XCTAssertTrue(move.pointer(CGPoint(x:-1000,y:-1000))); XCTAssertEqual(move.frame,CGRect(x:-380,y:-360,width:800,height:600))
        var edge = try XCTUnwrap(RemoteAppLocalMove(state:state(["x":32000]),order:order(2)))
        XCTAssertTrue(edge.pointer(CGPoint(x:10000,y:0))); XCTAssertEqual(edge.frame.maxX,32767)
        var negative = try XCTUnwrap(RemoteAppLocalMove(state:state(["x":-32760]),order:order(1)))
        XCTAssertTrue(negative.pointer(CGPoint(x:-10000,y:0))); XCTAssertEqual(negative.frame.minX,-32768)
        let before = negative.frame; XCTAssertFalse(negative.pointer(CGPoint(x:CGFloat.infinity,y:0))); XCTAssertEqual(negative.frame,before)
    }
    func testNewLimitsRecomputeTheCurrentPreviewWithoutChangingThePeerSnapshot() throws {
        var move = try XCTUnwrap(RemoteAppLocalMove(state:state(),order:order(8)))
        XCTAssertTrue(move.pointer(CGPoint(x:200,y:200))); XCTAssertEqual(move.frame.size,CGSize(width:600,height:400))
        var data = limits; data["max_track_width"]=450; data["max_track_height"]=250
        let mm = try XCTUnwrap(try state(["minmax":data]).minmax)
        XCTAssertTrue(move.refreshLimits(mm)); XCTAssertEqual(move.frame,CGRect(x:20,y:40,width:450,height:250))
        XCTAssertEqual(move.original.size,CGSize(width:400,height:200))
    }
    func testKeyboardMoveSizeSelectionCornersAndInvalidNavigation() throws {
        var move = try XCTUnwrap(RemoteAppLocalMove(state:state(),order:order(10)))
        XCTAssertTrue(move.arrow(dx:-1,dy:0,step:10)); XCTAssertTrue(move.arrow(dx:0,dy:1))
        XCTAssertEqual(move.frame,CGRect(x:10,y:41,width:400,height:200)); XCTAssertFalse(move.arrow(dx:Int.min,dy:0))
        var size = try XCTUnwrap(RemoteAppLocalMove(state:state(),order:order(11)))
        XCTAssertTrue(size.arrow(dx:-1,dy:0)); XCTAssertEqual(size.frame,size.original)
        XCTAssertTrue(size.arrow(dx:-1,dy:0)); XCTAssertTrue(size.arrow(dx:0,dy:-1))
        XCTAssertEqual(size.frame,CGRect(x:19,y:39,width:401,height:201))
        XCTAssertFalse(size.arrow(dx:1,dy:1)); XCTAssertFalse(size.pointer(.zero))
        XCTAssertNil(RemoteAppMoveOrder.decode(Data("{\"start\":true,\"type\":12,\"x\":0,\"y\":0}".utf8)))
        XCTAssertNil(RemoteAppMoveOrder.decode(Data("{\"start\":true,\"type\":1,\"x\":32768,\"y\":0}".utf8)))
    }
}
