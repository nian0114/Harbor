import Foundation
import XCTest
import CHarbor
@testable import HarborKit

final class TerminalRecordingFileTests: XCTestCase {
    private func encoded(_ type:UInt8,_ payload:Data,_ time:UInt64,_ offset:inout UInt64) throws -> Data {
        offset += 28+UInt64(payload.count);var bytes:UnsafeMutablePointer<UInt8>?,length=0
        let result=payload.withUnsafeBytes { hb_persist_encode(Int8(bitPattern:type),offset,time,$0.baseAddress,payload.count,&bytes,&length) }
        XCTAssertEqual(result,HB_OK);defer { free(bytes) };return Data(bytes:try XCTUnwrap(bytes),count:length)
    }
    private func file(_ body:[(UInt8,Data,UInt64)],complete:Bool=true) throws -> URL {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("hb-recording-\(UUID()).hbr")
        var offset:UInt64=0,data=Data()
        let header=Data(#"{"format":"harbor-recording","version":1,"rows":3,"cols":12,"input":false}"#.utf8)
        data += try encoded(72,header,0,&offset)
        for (type,payload,time) in body { data += try encoded(type,payload,time,&offset) }
        if complete { data += try encoded(88,Data(#"{"reason":"recording_end","exit_code":7}"#.utf8),1000,&offset) }
        try data.write(to:url);addTeardownBlock { try? FileManager.default.removeItem(at:url) };return url
    }
    func testTimedUTF8ModesResizeAndSeekingFromFreshState() throws {
        let first=Data("\u{1b}[31mA\u{1b}[?1049h\u{1b}[?2004h\u{1b}[?1003h".utf8)+Data([0xe4,0xb8])
        let url=try file([(79,first,0),(79,Data([0xad]),200),(82,Data([0,0,0,4,0,0,0,20]),400),(79,Data("\u{1b}[?1049lEND".utf8),700)])
        let document=try TerminalRecordingFile(url:url);XCTAssertTrue(document.complete);XCTAssertEqual(document.duration,1000)
        let state=try document.newState();try document.advance(state,to:250)
        XCTAssertTrue(hb_vt_altscreen(state.vt));XCTAssertTrue(hb_vt_bracketed_paste(state.vt));XCTAssertEqual(hb_vt_mouse_mode(state.vt),3)
        let chinese=try XCTUnwrap(hb_vt_get_text(state.vt,0,0,2,11,false));defer { free(chinese) }
        XCTAssertTrue(String(cString:chinese).contains("\u{4e2d}"));XCTAssertFalse(String(cString:chinese).contains("\u{fffd}"))
        try document.advance(state,to:1000);XCTAssertFalse(hb_vt_altscreen(state.vt))
        var rows:Int32=0,cols:Int32=0;hb_vt_size(state.vt,&rows,&cols);XCTAssertEqual(rows,4);XCTAssertEqual(cols,20)
        let earlier=try document.newState();try document.advance(earlier,to:0);hb_vt_size(earlier.vt,&rows,&cols)
        XCTAssertEqual(rows,3);XCTAssertEqual(cols,12);XCTAssertTrue(hb_vt_altscreen(earlier.vt))
    }
    func testInterruptedRecordingKeepsItsValidPrefixAndInputRecordsAreRejected() throws {
        let url=try file([(79,Data("prefix".utf8),100)],complete:false)
        let document=try TerminalRecordingFile(url:url);XCTAssertFalse(document.complete)
        let state=try document.newState();try document.advance(state,to:100)
        let text=try XCTUnwrap(hb_vt_get_text(state.vt,0,0,2,11,false));defer { free(text) };XCTAssertTrue(String(cString:text).contains("prefix"))
        let invalid=try file([(73,Data("forbidden-input".utf8),100)])
        XCTAssertThrowsError(try TerminalRecordingFile(url:invalid))
    }
    func testRejectsBadOffsetsAndCompressedLengthsAndCancelsLongSeek() throws {
        let url=try file([(79,Data("visible".utf8),100)])
        var bad=try Data(contentsOf:url);bad[19] ^= 1
        let original=try Data(contentsOf:url);try bad.write(to:url)
        XCTAssertThrowsError(try TerminalRecordingFile(url:url));try original.write(to:url)
        let doc=try TerminalRecordingFile(url:url),state=try doc.newState()
        XCTAssertThrowsError(try doc.advance(state,to:1000,cancelled:{ true }))
        let malformed=try file([(90,Data([0xff,0xff,0xff,0xff,0]),100)])
        let invalid=try TerminalRecordingFile(url:malformed),target=try invalid.newState()
        XCTAssertThrowsError(try invalid.advance(target,to:1000))
    }
}
