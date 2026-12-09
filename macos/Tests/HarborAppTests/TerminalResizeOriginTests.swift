import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalResizeOriginTests:XCTestCase {
    func testActualTerminalFrameChangesKeepTheInitialPromptAtTheTop() throws {
        let session = Session(shell:"/bin/cat",rows:40,cols:80,scrollback:100)
        let vt = try XCTUnwrap(session.vt), term = TerminalView()
        term.session = session
        term.onSizeChange = { rows,cols in hb_session_resize(session.sess,Int32(rows),Int32(cols)) }
        defer { term.onSizeChange = nil; term.session = nil; session.free_() }
        func resize(_ rows:Int) {
            let cell = term.cellSizePx()
            term.frame = NSRect(x:0,y:0,width:term.padX*2+80*cell.width,height:term.padY*2+CGFloat(rows)*cell.height)
            let deadline = Date(timeIntervalSinceNow:2)
            var vr:Int32 = 0, vc:Int32 = 0
            repeat {
                hb_vt_size(vt,&vr,&vc)
                if Int(vr) == rows && vc == 80 { break }
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.005))
            } while Date() < deadline
            XCTAssertEqual(Int(vr),rows); XCTAssertEqual(vc,80)
            var row:Int32 = -1
            hb_vt_cursor(vt,&row,nil,nil,nil,nil)
            XCTAssertEqual(row,0); XCTAssertEqual(hb_vt_scrollback_count(vt),0)
        }
        for rows in [24,40,1,40] { resize(rows) }
        let prompt = "initial-prompt> cd"
        prompt.withCString { hb_vt_feed(vt,$0,prompt.utf8.count) }
        for rows in [20,40] {
            resize(rows)
            let text = try XCTUnwrap(hb_vt_get_text(vt,0,0,0,79,false))
            XCTAssertTrue(String(cString:text).hasPrefix(prompt)); free(text)
            let runs = try XCTUnwrap(term.visualInfo["renderedRuns"] as? [[String:Any]])
            XCTAssertEqual(runs.first?["row"] as? Int,0)
            XCTAssertTrue((runs.first?["text"] as? String)?.hasPrefix(prompt) == true)
        }
        XCTAssertTrue(session.alive)
    }
}
