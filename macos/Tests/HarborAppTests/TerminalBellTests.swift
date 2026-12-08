import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalBellTests: XCTestCase {
    private final class Probe {
        weak var terminal: TerminalView?
        var bytes = Data()
        var bells = 0
    }

    private func fixture(_ body: (TerminalView, OpaquePointer, Probe) throws -> Void) throws {
        let vt = try XCTUnwrap(hb_vt_new(4, 60, 100)), probe = Probe()
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 640, height: 180)
        terminal.extVt = vt; terminal.extWritable = true
        probe.terminal = terminal
        let context = Unmanaged.passUnretained(probe).toOpaque()
        hb_vt_set_output_fn(vt, { bytes, count, context in
            guard let bytes, let context else { return }
            Unmanaged<Probe>.fromOpaque(context).takeUnretainedValue().bytes.append(Data(bytes: bytes, count: count))
        }, context)
        hb_vt_set_event_fn(vt, { event, context in
            guard let event, event.pointee.type == HB_VT_EV_BELL, let context else { return }
            let probe = Unmanaged<Probe>.fromOpaque(context).takeUnretainedValue()
            probe.bells += 1
            probe.terminal?.bell()
        }, context)
        defer { terminal.extVt = nil; hb_vt_free(vt) }
        let text = "\u{1b}[?25lterminal output\r\ncompletion prompt> "
        text.withCString { hb_vt_feed(vt, $0, text.utf8.count) }
        try body(terminal, vt, probe)
    }

    private func image(_ terminal: TerminalView) throws -> NSBitmapImageRep {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(terminal.bounds.width),
            height: Int(terminal.bounds.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: terminal.bounds.height); context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        terminal.draw(terminal.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
    }

    private func pixel(_ image: NSBitmapImageRep, x: Int, y: Int) -> [Int] {
        var result = [Int](repeating: 0, count: 4)
        image.getPixel(&result, atX: x, y: y)
        return result
    }

    func testCompletionBellDoesNotFlashTheTerminalContentOrChangeTabBytes() throws {
        try fixture { terminal, vt, probe in
            let before = try image(terminal)
            let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
            terminal.keyDown(with: tab)
            XCTAssertEqual(probe.bytes, Data([9]), "Tab completion must reach the server exactly once")
            XCTAssertEqual(probe.bells, 0, "Tab itself must not synthesize a bell")
            let reply = "\u{7}"
            reply.withCString { hb_vt_feed(vt, $0, reply.utf8.count) }
            let after = try image(terminal)
            XCTAssertEqual(probe.bells, 1, "Keep parsing the server's genuine BEL")
            var changedInteriorPixels = 0
            for y in stride(from: 4, to: 176, by: 8) {
                for x in stride(from: 4, to: 636, by: 8) {
                    if pixel(before, x: x, y: y) != pixel(after, x: x, y: y) { changedInteriorPixels += 1 }
                }
            }
            XCTAssertEqual(changedInteriorPixels, 0, "A completion bell must leave the terminal's interior pixels unchanged")
            XCTAssertNotEqual(pixel(before, x: 1, y: 90), pixel(after, x: 1, y: 90),
                "Show a localized edge indicator instead of changing the whole screen")
        }
    }

    func testRepeatedBellClearsAfterTheLatestSignalEvenWhileTrackingMenus() throws {
        try fixture { terminal, _, _ in
            CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: RunLoop.Mode.eventTracking.rawValue as CFString))
            func track(for interval: TimeInterval) {
                let deadline = Date(timeIntervalSinceNow: interval)
                while Date() < deadline { RunLoop.current.run(mode: .eventTracking, before: deadline) }
            }
            let before = try image(terminal)
            terminal.bell()
            track(for: 0.12)
            terminal.bell()
            track(for: 0.09)
            XCTAssertNotEqual(pixel(before, x: 1, y: 90), pixel(try image(terminal), x: 1, y: 90))
            track(for: 0.15)
            XCTAssertEqual(pixel(before, x: 1, y: 90), pixel(try image(terminal), x: 1, y: 90))
        }
    }
}
