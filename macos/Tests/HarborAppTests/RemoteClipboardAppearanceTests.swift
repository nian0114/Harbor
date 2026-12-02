import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RemoteClipboardAppearanceTests: XCTestCase {
    func testClipboardButtonsRenderTheSkinForegroundAndHoverBorderInEveryState() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        root.wantsLayer = true
        let button = SSHFlowButton("MMMMMMMM", kind: .clipboard)
        button.frame = NSRect(x: 20, y: 22, width: 320, height: 36); root.addSubview(button)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root; window.orderFrontRegardless()
        defer { window.close() }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        func rgb(_ color: NSColor) throws -> [Int] {
            let s = try XCTUnwrap(color.usingColorSpace(.sRGB))
            return [s.redComponent, s.greenComponent, s.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            root.layer?.backgroundColor = skin.color("content").color.cgColor; Theme.reapply()
            for selected in [false, true] {
                button.selected = selected
                for hovering in [false, true] {
                    if hovering { button.mouseEntered(with: event) } else { button.mouseExited(with: event) }
                    let bitmap = try XCTUnwrap(UICaptureBitmap(width: 360, height: 80))
                    bitmap.paint(root, in: root.bounds)
                    let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
                    func pixel(_ x: Int, _ y: Int) -> [Int] {
                        var p = [Int](repeating: 0, count: 4); image.getPixel(&p, atX: x, y: y); return Array(p.prefix(3))
                    }
                    let foreground = try rgb(skin.color(selected ? "accent-text" : hovering ? "text" : "text-2").color)
                    let border = try rgb(skin.color(selected ? "blue" : hovering ? "line-strong" : "line").color)
                    let fill = skin.color(selected ? "accent-soft" : "surface-2")
                    let base = pixel(10, 40)
                    let background = zip([fill.r, fill.g, fill.b], base).map {
                        Int(($0.0 * 255 * fill.a + CGFloat($0.1) * (1-fill.a)).rounded())
                    }
                    // Sample solid ink in the actual custom-drawn text and
                    // the full-coverage outside row of the 1.5pt outline.
                    let ink = (30..<50).flatMap { y in (110..<250).map { x in pixel(x, y) } }
                    XCTAssertTrue(ink.contains(foreground), "\(skin.id), selected=\(selected), hover=\(hovering): text \(foreground)")
                    XCTAssertEqual(pixel(180, 22), border, "\(skin.id), selected=\(selected), hover=\(hovering): edge")
                    XCTAssertTrue(zip(pixel(40, 40), background).allSatisfy { abs($0-$1) <= 1 },
                                  "\(skin.id), selected=\(selected), hover=\(hovering): fill")
                }
            }
        }
    }

    func testClipboardChoicesKeepSelectionAndKeyboardActionsWithoutAConnection() throws {
        let editor = RemoteSettingsEditor(session: true)
        editor.frame = NSRect(x: 0, y: 0, width: 476, height: editor.requiredHeight)
        var changes: [RemoteDesktopSettings.Clipboard] = []
        editor.onChange = { if let settings = $0 { changes.append(settings.clipboard) } }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let buttons = all(editor).compactMap { $0 as? SSHFlowButton }.filter { $0.kind == .clipboard }
        XCTAssertEqual(buttons.count, 4)
        for (index, policy) in RemoteDesktopSettings.Clipboard.allCases.enumerated() {
            let button = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier() == "rd-clip-" + policy.rawValue })
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
            button.keyDown(with: event); editor.layoutSubtreeIfNeeded()
            XCTAssertEqual(editor.value?.clipboard, policy)
            XCTAssertEqual(changes.count, index + 1); XCTAssertEqual(changes.last, policy)
            XCTAssertEqual(buttons.filter(\.selected).count, 1); XCTAssertTrue(button.selected)
            XCTAssertEqual(button.frame.height, 36)
        }
    }
}
