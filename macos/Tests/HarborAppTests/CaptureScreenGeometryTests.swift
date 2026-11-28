import AppKit
import XCTest
@testable import Harbor

final class CaptureScreenGeometryTests:XCTestCase {
    func testNewGuiSessionSelectsARealDisplayThatFitsWithoutCroppingTheViewport() {
        let primary = NSRect(x:0,y:58,width:1440,height:891)
        let external = NSRect(x:1440,y:0,width:2560,height:1400)
        let baseline = NSSize(width:1400,height:900)
        XCTAssertEqual(DevServer.captureScreenFrame(current:primary,available:[primary,external],size:baseline),external)
        XCTAssertEqual(DevServer.captureScreenFrame(current:external,available:[primary,external],size:baseline),external)
        XCTAssertEqual(DevServer.captureScreenFrame(current:primary,available:[primary,external],size:NSSize(width:640,height:480)),primary)
        XCTAssertNil(DevServer.captureScreenFrame(current:primary,available:[primary],size:baseline))
    }
}
