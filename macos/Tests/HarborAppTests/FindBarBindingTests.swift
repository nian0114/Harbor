import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class FindBarBindingTests:XCTestCase {
    func testRebindingOnlyObservesTheCurrentTerminalAndPreservesOtherThemeConsumers() {
        let first = TerminalView(), second = TerminalView(), bar = FindBar()
        var notifications = 0
        first.onThemeChange = { notifications += 1 }
        bar.bind(first); bar.bind(second)
        second.theme = .for("ubuntu")
        XCTAssertEqual(bar.layer?.backgroundColor,second.theme.bar.color.cgColor)
        first.theme = .for("light")
        XCTAssertEqual(notifications,1)
        XCTAssertEqual(bar.layer?.backgroundColor,second.theme.bar.color.cgColor)
        XCTAssertEqual(bar.count.textColor,second.theme.dim.color)
    }
    func testCounterUpdatesOnRealOutputAndIgnoresAnOldBinding() throws {
        let first = TerminalView(), second = TerminalView(), bar = FindBar()
        let a = try XCTUnwrap(hb_vt_new(6,80,20)), b = try XCTUnwrap(hb_vt_new(6,80,20))
        first.extVt = a;second.extVt = b
        defer { first.extVt = nil;second.extVt = nil;hb_vt_free(a);hb_vt_free(b) }
        func feed(_ text:String,_ vt:OpaquePointer) { text.withCString { hb_vt_feed(vt,$0,text.utf8.count) } }
        func refresh(_ terminal:TerminalView) {
            _ = terminal.visualInfo
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.12))
        }
        feed("Harbor first",a);bar.bind(first);bar.devSet("harbor");XCTAssertEqual(bar.countText,"1/1")
        feed("\r\nHarbor second",a);refresh(first);XCTAssertEqual(bar.countText,"1/2")
        feed("Harbor other",b);bar.bind(second);bar.devSet("harbor");XCTAssertEqual(bar.countText,"1/1")
        feed("\r\nHarbor third",a);refresh(first);XCTAssertEqual(bar.countText,"1/1")
        feed("\u{1b}[2J\u{1b}[Hno match",b);refresh(second);XCTAssertEqual(bar.countText,"0/0")
    }

}
