import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalFocusReportingTests: XCTestCase {
    private final class Window: NSWindow {
        var key = true
        override var isKeyWindow: Bool { key }
    }
    private final class Output { var bytes = Data() }

    private func fixture(_ body: (TerminalView, Window, OpaquePointer, Output) throws -> Void) throws {
        let vt = try XCTUnwrap(hb_vt_new(24, 80, 100)), output = Output()
        let terminal = TerminalView(), window = Window(contentRect: NSRect(x:0,y:0,width:800,height:500),
            styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = terminal
        terminal.extVt = vt; terminal.extWritable = true
        hb_vt_set_output_fn(vt, { bytes, count, context in
            guard let bytes, let context else { return }
            Unmanaged<Output>.fromOpaque(context).takeUnretainedValue().bytes.append(Data(bytes:bytes,count:count))
        }, Unmanaged.passUnretained(output).toOpaque())
        let setup = "\u{1b}[?1004h"
        setup.withCString { hb_vt_feed(vt,$0,setup.utf8.count) }
        defer { terminal.extVt = nil; window.close(); hb_vt_free(vt) }
        XCTAssertTrue(window.makeFirstResponder(terminal))
        // The host can already be active when AppKit accepts first responder.
        terminal.updateTerminalFocus(applicationActive:false)
        output.bytes.removeAll()
        try body(terminal,window,vt,output)
    }

    func testApplicationAndWindowFocusReachTheTUIWithoutDuplicateReports() throws {
        try fixture { terminal, window, _, output in
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I")
            terminal.updateTerminalFocus(applicationActive:true)
            NotificationCenter.default.post(name:NSApplication.didResignActiveNotification,object:NSApp)
            NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I\u{1b}[O")
            terminal.updateTerminalFocus(applicationActive:true)
            window.key = false
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I\u{1b}[O\u{1b}[I\u{1b}[O")
        }
    }

    func testHiddenTabsAndOtherPaneRespondersReportFocusOut() throws {
        try fixture { terminal, window, _, output in
            terminal.updateTerminalFocus(applicationActive:true)
            terminal.isHidden = true
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I\u{1b}[O")
            terminal.isHidden = false
            XCTAssertTrue(window.makeFirstResponder(terminal)) // Tab selection restores its input responder.
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertTrue(window.makeFirstResponder(window))
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I\u{1b}[O\u{1b}[I\u{1b}[O")
        }
    }

    func testDetachmentAndVTReplacementReleaseOldFocusAndRespectReadOnlyPeers() throws {
        try fixture { terminal, window, vt, output in
            terminal.updateTerminalFocus(applicationActive:true)
            terminal.removeFromSuperview()
            XCTAssertEqual(String(decoding:output.bytes,as:UTF8.self),"\u{1b}[I\u{1b}[O")
            window.contentView = terminal
            XCTAssertTrue(window.makeFirstResponder(terminal))
            terminal.updateTerminalFocus(applicationActive:true)
            terminal.extVt = nil
            XCTAssertTrue(String(decoding:output.bytes,as:UTF8.self).hasSuffix("\u{1b}[I\u{1b}[O"))
            output.bytes.removeAll()
            terminal.extWritable = false; terminal.extVt = vt
            terminal.updateTerminalFocus(applicationActive:true)
            XCTAssertTrue(output.bytes.isEmpty,"A read-only shared terminal must not send protocol input to its host")
        }
    }

    func testFocusReportingIsOptInAndDoesNotWriteWithoutMode1004() throws {
        try fixture { terminal, _, vt, output in
            let disable = "\u{1b}[?1004l"
            disable.withCString { hb_vt_feed(vt,$0,disable.utf8.count) }
            terminal.updateTerminalFocus(applicationActive:true)
            terminal.updateTerminalFocus(applicationActive:false)
            XCTAssertTrue(output.bytes.isEmpty)
        }
    }
}
