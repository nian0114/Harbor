import XCTest
@testable import Harbor

final class AgentVideoTests: XCTestCase {
    func testFirstFrameAndDeltaBounds() throws {
        var header = Data("HAV1".utf8)
        header.append(contentsOf:[1,0,0,0,0,0,0,0,0,0,0,0,0,5,208,2])
        XCTAssertEqual(try XCTUnwrap(AgentVideoHeader(header,expected:1)).count,1280*720*4)
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        XCTAssertNil(AgentVideoHeader(header.dropLast(),expected:1))
        header[16] = 1; header[17] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:1))
        header[4] = 2
        XCTAssertEqual(AgentVideoHeader(header,expected:2)?.count,720*4)
        header[14] = 1
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        header[14] = 0; header[16] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:2))
        header[16] = 1; header[0] = 0
        XCTAssertNil(AgentVideoHeader(header,expected:2))
    }

    func testMismatchedMarkerIsRejected() {
        var pixels = Data(count:1280*720*4)
        for bit in 0..<16 {
            let i = (360*1280+64+8*bit+4)*4
            pixels.replaceSubrange(i..<i+4,with:bit == 0 ? [0x96,0xdd,0xf6,0xff] : [0xa4,0xbd,0x38,0xff])
        }
        XCTAssertTrue(AgentVideo.matchesPattern(pixels,serial:1))
        XCTAssertFalse(AgentVideo.matchesPattern(pixels,serial:513))
        XCTAssertFalse(AgentVideo.matchesPattern(pixels.dropLast(),serial:1))
    }
}
