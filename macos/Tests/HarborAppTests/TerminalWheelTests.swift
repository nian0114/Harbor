import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalWheelTests: XCTestCase {
    private final class Output { var bytes = Data() }
    private final class MouseWheel:NSEvent {
        var lineDelta:CGFloat=0
        override var type:NSEvent.EventType { .scrollWheel }
        override var hasPreciseScrollingDeltas:Bool { false }
        override var deltaY:CGFloat { lineDelta }
        override var scrollingDeltaY:CGFloat { 0 }
        override var isDirectionInvertedFromDevice:Bool { true }
    }

    private func fixture(_ body: (TerminalView, OpaquePointer, Output) throws -> Void) throws {
        let vt = try XCTUnwrap(hb_vt_new(8, 60, 100)), output = Output()
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 640, height: 180)
        terminal.extVt = vt
        terminal.extWritable = true
        hb_vt_set_output_fn(vt, { bytes, count, context in
            guard let bytes, let context else { return }
            Unmanaged<Output>.fromOpaque(context).takeUnretainedValue().bytes.append(Data(bytes: bytes, count: count))
        }, Unmanaged.passUnretained(output).toOpaque())
        defer { terminal.extVt = nil; hb_vt_free(vt) }
        let text = (0..<40).map { "line-\($0)\r\n" }.joined()
        text.withCString { hb_vt_feed(vt, $0, text.utf8.count) }
        try body(terminal, vt, output)
    }

    private func wheel(_ delta: Int32, precise: Bool = false) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line,
            wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertEqual(event.hasPreciseScrollingDeltas, precise)
        return event
    }

    func testWheelUpReadsHistoryAndDownReturnsToLiveOutputBeforeFirstDraw() throws {
        try fixture { terminal, _, output in
            terminal.scrollWheel(with: try wheel(3))
            XCTAssertEqual(terminal.scrollOff, 3)
            XCTAssertTrue(terminal.renderedRow(0)?.runs.contains { $0.text.string.contains("line-30") } == true)
            terminal.scrollWheel(with: try wheel(-2))
            XCTAssertEqual(terminal.scrollOff, 1)
            terminal.scrollWheel(with: try wheel(-1))
            XCTAssertEqual(terminal.scrollOff, 0)
            XCTAssertTrue(output.bytes.isEmpty, "Reading history must not send keys to the remote shell")
        }
    }

    func testPreciseWheelAccumulatesSmallDeltasInBothDirections() throws {
        try fixture { terminal, _, _ in
            let height = terminal.cellSizePx().height
            for _ in 0..<Int(ceil(height)) { terminal.scrollWheel(with: try wheel(1, precise: true)) }
            XCTAssertEqual(terminal.scrollOff, 1)
            for _ in 0..<Int(ceil(height)) { terminal.scrollWheel(with: try wheel(-1, precise: true)) }
            XCTAssertEqual(terminal.scrollOff, 0)
        }
    }
    func testMouseUsesNativeLineDeltaAndDoesNotInvertTheSystemDirectionAgain() throws {
        try fixture { terminal, _, _ in
            let event=MouseWheel();event.lineDelta=4
            terminal.scrollWheel(with:event);XCTAssertEqual(terminal.scrollOff,4)
            event.lineDelta = -3
            terminal.scrollWheel(with:event);XCTAssertEqual(terminal.scrollOff,1)
        }
    }

    func testHistoryBoundsDoNotTrapTheNextReverseScroll() throws {
        try fixture { terminal, vt, _ in
            terminal.scrollWheel(with: try wheel(-100))
            XCTAssertEqual(terminal.scrollOff, 0)
            terminal.scrollWheel(with: try wheel(1))
            XCTAssertEqual(terminal.scrollOff, 1)
            terminal.scrollWheel(with: try wheel(100))
            XCTAssertEqual(terminal.scrollOff, Int(hb_vt_scrollback_count(vt)))
            terminal.scrollWheel(with: try wheel(-1))
            XCTAssertEqual(terminal.scrollOff, Int(hb_vt_scrollback_count(vt)) - 1)
        }
    }

    func testClearingScrollbackClampsTheVisibleOffset() throws {
        try fixture { terminal, vt, _ in
            terminal.scrollWheel(with: try wheel(5))
            XCTAssertEqual(terminal.scrollOff, 5)
            hb_vt_hard_reset(vt)
            _ = terminal.renderedRow(0)
            XCTAssertEqual(terminal.scrollOff, 0)
        }
    }

    func testAlternateScreenWheelStillSendsArrowsAndIgnoresZeroDelta() throws {
        try fixture { terminal, vt, output in
            let sequence = "\u{1b}[?1049h"
            sequence.withCString { hb_vt_feed(vt, $0, sequence.utf8.count) }
            terminal.scrollWheel(with: try wheel(0))
            XCTAssertTrue(output.bytes.isEmpty)
            terminal.scrollWheel(with: try wheel(1))
            terminal.scrollWheel(with: try wheel(-1))
            XCTAssertEqual(output.bytes, Data("\u{1b}[A\u{1b}[B".utf8))
            XCTAssertEqual(terminal.scrollOff, 0)
        }
    }

    func testReadOnlyPeerCanReadHistoryWithoutSendingInput() throws {
        try fixture { terminal, _, output in
            terminal.extWritable = false
            terminal.scrollWheel(with: try wheel(2))
            XCTAssertEqual(terminal.scrollOff, 2)
            XCTAssertTrue(output.bytes.isEmpty)
        }
    }
    func testTypingAndIMECompositionReturnToInputWithoutWaitingForRemoteOutput() throws {
        try fixture { terminal, _, output in
            terminal.scrollWheel(with: try wheel(4))
            terminal.insertText("x",replacementRange:NSRange(location:NSNotFound,length:0))
            XCTAssertEqual(terminal.scrollOff,0)
            XCTAssertEqual(output.bytes,Data("x".utf8))
            terminal.scrollWheel(with: try wheel(4))
            terminal.setMarkedText("\u{62fc}",selectedRange:NSRange(location:1,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            XCTAssertEqual(terminal.scrollOff,0)
            XCTAssertEqual(output.bytes,Data("x".utf8),"IME preedit must not send incomplete input")
        }
    }
    func testReadOnlyPeerTypingDoesNotLoseHistoryPosition() throws {
        try fixture { terminal, _, output in
            terminal.extWritable=false
            terminal.scrollWheel(with: try wheel(4))
            terminal.insertText("x",replacementRange:NSRange(location:NSNotFound,length:0))
            XCTAssertEqual(terminal.scrollOff,4)
            XCTAssertTrue(output.bytes.isEmpty)
        }
    }
}
