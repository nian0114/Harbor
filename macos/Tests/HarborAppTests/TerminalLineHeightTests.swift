import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalLineHeightTests: XCTestCase {
    func testPitchUsesRequestedSizeAcrossFontsAndRetainsFractionalLegacyValues() {
        let term = TerminalView()
        for font in ["system", "SF Mono", "Menlo", "Monaco", "Courier New", "Fira Code"] {
            term.fontName = font
            for size: CGFloat in [10, 13, 20] {
                term.fontSize = size
                let columns = term.cellSizePx().width
                for multiple: CGFloat in [1.15, 1.2, 1.5, 2] {
                    term.lineHeight = multiple
                    XCTAssertEqual(term.cellSizePx().height, size*multiple, accuracy: 0.00001, font)
                    XCTAssertEqual(term.cellSizePx().width, columns)
                    XCTAssertEqual(term.fontSize, size); XCTAssertEqual(term.lineHeight, multiple)
                }
            }
        }
    }
    private func render(_ term: TerminalView, scale: Int, name: String) throws -> NSBitmapImageRep {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(term.bounds.width)*scale,
            height: Int(term.bounds.height)*scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: term.bounds.height*CGFloat(scale)); context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        term.draw(term.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        if let directory = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            let path = URL(fileURLWithPath: directory); try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try image.representation(using: .png, properties: [:])?.write(to: path.appendingPathComponent(name+".png"))
        }
        return image
    }
    func testFractionalRowsShareCursorPixelsSelectionAndMouseHitGeometry() throws {
        let vt = try XCTUnwrap(hb_vt_new(8, 80, 0)); defer { hb_vt_free(vt) }
        let term = TerminalView(), window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 800, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; term.frame = window.contentView!.bounds
        window.contentView!.addSubview(term); term.extVt = vt
        defer { term.extVt = nil; window.close() }
        let sample = "ASCII\t\t|\r\n中🙂e\u{301}\t\t|\r\n日本語 / 한국어\t|\u{1b}[4;7H\u{1b}[2 q"
        sample.withCString { hb_vt_feed(vt, $0, sample.utf8.count) }
        let generation = hb_vt_generation(vt), text = try XCTUnwrap(term.accessibilityValue() as? String)
        let selected = (text as NSString).range(of: "中🙂e\u{301}")
        for font in ["system", "SF Mono", "Menlo"] {
            term.fontName = font
            for size: CGFloat in [10, 13, 20] {
                term.fontSize = size
                for multiple: CGFloat in [1.2, 1.5] {
                    term.lineHeight = multiple
                    let cell = term.cellSizePx(), expectedPitch = size*multiple
                    XCTAssertEqual(cell.height, expectedPitch, accuracy: 0.00001)
                    term.setAccessibilitySelectedTextRange(selected)
                    let frame = term.accessibilityFrame(for: NSRange(location: selected.location, length: 1))
                    XCTAssertEqual(frame.height, expectedPitch, accuracy: 0.001)
                    XCTAssertEqual(term.accessibilityString(for: term.accessibilityRange(for: NSPoint(x: frame.midX, y: frame.midY))), "中")
                    func event(_ type: NSEvent.EventType, column: CGFloat) throws -> NSEvent {
                        let point = term.convert(NSPoint(x: term.padX+column*cell.width, y: term.padY+1.5*expectedPitch), to: nil)
                        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                    }
                    term.mouseDown(with: try event(.leftMouseDown, column: 0.2))
                    term.mouseDragged(with: try event(.leftMouseDragged, column: 5.2))
                    term.mouseUp(with: try event(.leftMouseUp, column: 5.2))
                    XCTAssertEqual(term.accessibilitySelectedText(), "中🙂e\u{301}")
                    for scale in [1, 2] {
                        let image = try render(term, scale: scale, name: "pitch-\(font.replacingOccurrences(of: " ", with: "-"))-\(Int(size))-\(multiple)-\(scale)x")
                        let x = term.padX+6.5*cell.width, y = term.padY+3.5*expectedPitch
                        var pixel = [Int](repeating: 0, count: 4)
                        image.getPixel(&pixel, atX: Int(x*CGFloat(scale)), y: Int(y*CGFloat(scale)))
                        let fg = term.theme.cursor, bg = term.theme.bg
                        for (actual, expected) in zip(pixel.prefix(3), [fg.r*0.85+bg.r*0.15, fg.g*0.85+bg.g*0.15, fg.b*0.85+bg.b*0.15]) {
                            XCTAssertEqual(Double(actual)/255, expected, accuracy: 2.0/255, "Cursor pixels must use the fractional row geometry")
                        }
                    }
                }
            }
        }
        XCTAssertEqual(term.accessibilityValue() as? String, text)
        XCTAssertEqual(hb_vt_generation(vt), generation, "Rendering and hit-testing must not rewrite terminal bytes or cursor state")
    }
    func testRealPTYSttyReceivesTheVisibleRowsAfterMetricsAndWindowChanges() throws {
        let term = TerminalView(), session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        term.session = session
        defer { term.session = nil; session.onEvent = nil; session.close() }
        term.onSizeChange = { rows, columns in hb_session_resize(session.sess, Int32(rows), Int32(columns)) }
        for (index, metrics) in [(CGFloat(13), CGFloat(1.5), CGFloat(400)), (13, 1.2, 600), (20, 1.5, 700)].enumerated() {
            term.fontSize = metrics.0; term.lineHeight = metrics.1
            term.frame = NSRect(x: 0, y: 0, width: 800, height: metrics.2)
            let rows = term.rows(), columns = term.cols()
            // Size notifications coalesce layout on the main queue. Wait for
            // the real backend resize before asking the shell for its size.
            let deadline = Date(timeIntervalSinceNow:2)
            var actualRows:Int32 = 0, actualCols:Int32 = 0
            repeat {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.005))
                hb_vt_size(session.vt,&actualRows,&actualCols)
            } while (actualRows != Int32(rows) || actualCols != Int32(columns)) && Date() < deadline
            XCTAssertEqual(actualRows,Int32(rows)); XCTAssertEqual(actualCols,Int32(columns))
            let marker = "PITCH_\(index)_", expected = marker+"\(rows) \(columns)"
            let done = expectation(description: "PTY stty matches the visible fractional grid")
            var received = false
            session.onEvent = { event in
                guard event.type == HB_SESS_EV_OUTPUT, !received, let vt = session.vt else { return }
                var vr: Int32 = 0, vc: Int32 = 0; hb_vt_size(vt, &vr, &vc)
                guard let buffer = hb_vt_get_text(vt, 0, 0, vr-1, vc-1, false) else { return }; defer { free(buffer) }
                if String(cString: buffer).contains(expected) {
                    XCTAssertEqual(Int(vr), rows); XCTAssertEqual(Int(vc), columns)
                    received = true; done.fulfill()
                }
            }
            // /bin/sh has no interactive history file; stty reads the real
            // PTY dimensions after the same core resize used by MainWindow.
            let command = "printf '\(marker)'; stty size\n"
            command.withCString { hb_session_write(session.sess, $0, command.utf8.count) }
            wait(for: [done], timeout: 5)
            XCTAssertTrue(received)
        }
    }
}
