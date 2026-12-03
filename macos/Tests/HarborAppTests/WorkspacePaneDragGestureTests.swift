import XCTest
@testable import Harbor

final class WorkspacePaneDragGestureTests:XCTestCase {
    func testMovementActivatesAtEightPointsWithoutAHoldTimer() {
        for end in [CGPoint(x:8,y:0),CGPoint(x:0,y:-8),CGPoint(x:4.8,y:6.4)] {
            var gesture=WorkspacePaneDragGesture();gesture.begin(at:.zero)
            XCTAssertFalse(gesture.move(to:CGPoint(x:7,y:0)))
            XCTAssertTrue(gesture.move(to:end))
            XCTAssertTrue(gesture.move(to:.zero),"Crossing back cannot deactivate an established drag")
            XCTAssertTrue(gesture.finish());XCTAssertFalse(gesture.isDragging)
        }
    }
    func testCancelReleaseAndFreshPressNeverLeakAnOldDrag() {
        var gesture=WorkspacePaneDragGesture()
        XCTAssertFalse(gesture.move(to:CGPoint(x:100,y:100)))
        gesture.begin(at:CGPoint(x:10,y:10))
        XCTAssertFalse(gesture.move(to:CGPoint(x:10,y:10)))
        XCTAssertFalse(gesture.finish())
        gesture.begin(at:.zero);XCTAssertTrue(gesture.move(to:CGPoint(x:10,y:0)))
        gesture.cancel();XCTAssertFalse(gesture.finish());XCTAssertFalse(gesture.move(to:CGPoint(x:100,y:0)))
        gesture.begin(at:.zero);XCTAssertTrue(gesture.move(to:CGPoint(x:8,y:0)))
        gesture.begin(at:CGPoint(x:50,y:50));XCTAssertFalse(gesture.isDragging)
        XCTAssertFalse(gesture.move(to:CGPoint(x:51,y:51)));XCTAssertFalse(gesture.finish())
    }
}
