import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalMouseReportingTests: XCTestCase {
    private final class Output { var bytes = Data() }
    func testDragAndMoveModesReportMotionWithoutSelectingText() throws {
        for mode in [1000, 1002, 1003] {
            let vt = try XCTUnwrap(hb_vt_new(24, 80, 100)), output = Output()
            let terminal = TerminalView()
            terminal.frame = NSRect(x:0, y:0, width:800, height:500)
            terminal.extVt = vt; terminal.extWritable = true
            defer { terminal.extVt = nil; hb_vt_free(vt) }
            hb_vt_set_output_fn(vt, { bytes, count, context in
                guard let bytes, let context else { return }
                Unmanaged<Output>.fromOpaque(context).takeUnretainedValue().bytes.append(Data(bytes:bytes, count:count))
            }, Unmanaged.passUnretained(output).toOpaque())
            let setup = "\u{1b}[?1006h\u{1b}[?\(mode)h"
            setup.withCString { hb_vt_feed(vt, $0, setup.utf8.count) }
            func event(_ type:NSEvent.EventType, _ x:CGFloat,flags:NSEvent.ModifierFlags = []) -> NSEvent {
                NSEvent.mouseEvent(with:type, location:NSPoint(x:x,y:20), modifierFlags:flags, timestamp:0,
                    windowNumber:0, context:nil, eventNumber:0, clickCount:1, pressure:1)!
            }
            terminal.mouseDown(with:event(.leftMouseDown,20)); output.bytes.removeAll()
            terminal.mouseDragged(with:event(.leftMouseDragged,80))
            XCTAssertEqual(!output.bytes.isEmpty, mode >= 1002)
            if mode >= 1002 { XCTAssertTrue(String(decoding:output.bytes,as:UTF8.self).contains("[<32;")) }
            terminal.mouseUp(with:event(.leftMouseUp,80)); output.bytes.removeAll()
            terminal.mouseMoved(with:event(.mouseMoved,140))
            XCTAssertEqual(!output.bytes.isEmpty, mode == 1003)
            terminal.mouseDown(with:event(.leftMouseDown,20)); output.bytes.removeAll()
            terminal.mouseUp(with:event(.leftMouseUp,20,flags:.shift))
            XCTAssertTrue(String(decoding:output.bytes,as:UTF8.self).hasSuffix("m"),"A modifier change must not leave the application button held")
            output.bytes.removeAll()
            terminal.mouseDown(with:event(.leftMouseDown,20,flags:.shift))
            terminal.mouseDragged(with:event(.leftMouseDragged,80,flags:.shift))
            terminal.mouseUp(with:event(.leftMouseUp,80,flags:.shift))
            XCTAssertTrue(output.bytes.isEmpty,"Shift selection must remain local")
        }
    }
}
