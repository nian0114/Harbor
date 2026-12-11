import XCTest
@testable import HarborKit

final class RemoteDesktopLayoutTests:XCTestCase {
    func testRetinaAutoUsesPhysicalPixelsAndExplicitResolutionsRemainLiteral() {
        var settings = RemoteDesktopSettings()
        let retina = RemoteDesktopLayout(settings:settings,width:1200,height:800,backingScale:2,rdp:true)
        XCTAssertEqual(retina.width,2400); XCTAssertEqual(retina.height,1600)
        XCTAssertEqual(retina.desktopScale,200); XCTAssertEqual(retina.deviceScale,180)
        settings.resolution = "1920x1080"
        let fixed = RemoteDesktopLayout(settings:settings,width:1200,height:800,backingScale:2,rdp:true)
        XCTAssertEqual(fixed.width,1920); XCTAssertEqual(fixed.height,1080)
        XCTAssertEqual(fixed.desktopScale,200)
        let external = RemoteDesktopLayout(settings:settings,width:1200,height:800,backingScale:1,rdp:true)
        XCTAssertNotEqual(fixed,external,"Moving screens must resend DPI even when the pixel size stays fixed")
        XCTAssertEqual(external.desktopScale,100); XCTAssertEqual(external.deviceScale,100)
    }
    func testVncDoesNotReceiveRdpScaleAndRequestsStayWithinProtocolBounds() {
        let settings = RemoteDesktopSettings()
        let vnc = RemoteDesktopLayout(settings:settings,width:1200,height:800,backingScale:2,rdp:false)
        XCTAssertEqual(vnc.width,1200); XCTAssertEqual(vnc.height,800)
        XCTAssertEqual(vnc.desktopScale,100); XCTAssertEqual(vnc.deviceScale,100)
        let maximum = RemoteDesktopLayout(settings:settings,width:10_000,height:10_000,backingScale:10,rdp:true)
        XCTAssertEqual(maximum.width,5120); XCTAssertEqual(maximum.height,2880)
        XCTAssertEqual(maximum.desktopScale,500); XCTAssertEqual(maximum.deviceScale,180)
        let invalid = RemoteDesktopLayout(settings:settings,width:.nan,height:-1,backingScale:.infinity,rdp:true)
        XCTAssertEqual(invalid.width,200); XCTAssertEqual(invalid.height,200)
        XCTAssertEqual(invalid.desktopScale,100)
    }
}
