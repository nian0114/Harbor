import AppKit
import XCTest
import CHarbor
@testable import Harbor

final class RecordingPlaybackTabTests: XCTestCase {
    func testPlaybackNeverCreatesAWritableOrRunningSession() throws {
        _ = NSApplication.shared
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("hb-player-\(UUID()).hbr")
        defer { try? FileManager.default.removeItem(at:url) }
        var data=Data(),offset:UInt64=0
        let records:[(CChar,String,UInt64)] = [
            (72,#"{"format":"harbor-recording","version":1,"rows":3,"cols":20,"input":false}"#,0),
            (79,"SAVED-OUTPUT",0),(88,#"{"reason":"recording_end","exit_code":0}"#,1000)]
        for (type,payload,time) in records {
            let bytes=Data(payload.utf8);offset+=28+UInt64(bytes.count);var encoded:UnsafeMutablePointer<UInt8>?,size=0
            XCTAssertEqual(bytes.withUnsafeBytes { hb_persist_encode(type,offset,time,$0.baseAddress,bytes.count,&encoded,&size) },HB_OK)
            data.append(Data(bytes:try XCTUnwrap(encoded),count:size));free(encoded)
        }
        try data.write(to:url)
        let tab=RecordingPlaybackTab(url:url)
        defer { tab.kill() }
        let deadline=Date().addingTimeInterval(3)
        while tab.term?.extVt == nil,Date()<deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
        XCTAssertNotNil(tab.term?.extVt);XCTAssertNil(tab.session);XCTAssertTrue(tab.allSessions.isEmpty)
        XCTAssertFalse(tab.running);XCTAssertEqual(tab.onlineCount,0);XCTAssertFalse(tab.wakeReconnectable);XCTAssertNil(tab.wsClone())
        XCTAssertEqual(tab.term?.extWritable,false)
        tab.restart();tab.startSession();tab.wsReconnect();XCTAssertNil(tab.session)
        tab.kill();XCTAssertNil(tab.term?.extVt)
    }
}
