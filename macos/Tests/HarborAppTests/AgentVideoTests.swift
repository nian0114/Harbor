import XCTest
@testable import Harbor

final class AgentVideoTests: XCTestCase {
    func testPacingWarmupAndLongIntervalBoundary() throws {
        var stats = FramePacingStats(targetFPS:120,sourceVerified:true)
        XCTAssertFalse(stats.record(serial:1,at:1))
        XCTAssertFalse(stats.record(serial:3,at:1.999))
        XCTAssertTrue(stats.record(serial:4,at:2))
        XCTAssertTrue(stats.record(serial:5,at:2.0125))
        XCTAssertTrue(stats.record(serial:7,at:2.03))
        let r = stats.report
        XCTAssertEqual(r.shown,5)
        XCTAssertEqual(r.measured,3)
        XCTAssertEqual(r.fps,2/0.03,accuracy:0.0001)
        XCTAssertEqual(r.longIntervalRatio,0.5)
        XCTAssertEqual(r.lossRatio,0.25)
        XCTAssertEqual(r.sourceFrames,4)
        XCTAssertEqual(stats.report(through:9).lostFrames,3)
        XCTAssertEqual(stats.report(through:9).lossRatio,0.5)
        XCTAssertNoThrow(try JSONDecoder().decode(FramePacingStats.Report.self,from:Data(r.json().utf8)))
    }
    func testPacingRejectsStaleCallbacksAndAcceptsWrap() {
        var stats = FramePacingStats(targetFPS:60,sourceVerified:true)
        stats.record(serial:UInt64.max-1,at:1)
        stats.record(serial:UInt64.max,at:2)
        XCTAssertTrue(stats.record(serial:0,at:2.01))
        XCTAssertFalse(stats.record(serial:0,at:2.02))
        XCTAssertFalse(stats.record(serial:UInt64.max,at:2.03))
        XCTAssertFalse(stats.record(serial:1,at:2))
        XCTAssertFalse(stats.record(serial:1,at:.nan))
        XCTAssertFalse(stats.record(serial:nil,at:2.04))
        XCTAssertEqual(stats.report.rejected,5)
        XCTAssertEqual(stats.report.lostFrames,0)
    }
    func testUnmarkedCallbacksCannotProveSourceFrameLoss() {
        var stats = FramePacingStats(targetFPS:120,sourceVerified:false)
        for t in [1.0,2,2.1] { stats.record(serial:nil,at:t) }
        XCTAssertEqual(stats.report.measured,2)
        XCTAssertNil(stats.report.sourceFrames)
        XCTAssertNil(stats.report.lostFrames)
        XCTAssertNil(stats.report.lossRatio)
    }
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
