import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class DangerButtonHoverTests: XCTestCase {
    private func event() throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,
            modifierFlags: [],timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
    }
    private func check(_ actual: NSColor?,_ source: NSColor,factor: CGFloat,file: StaticString = #filePath,line: UInt = #line) throws {
        let a = try XCTUnwrap(actual?.usingColorSpace(.sRGB)), b = try XCTUnwrap(source.usingColorSpace(.sRGB))
        XCTAssertEqual(a.redComponent,b.redComponent*factor,accuracy: 0.0001,file: file,line: line)
        XCTAssertEqual(a.greenComponent,b.greenComponent*factor,accuracy: 0.0001,file: file,line: line)
        XCTAssertEqual(a.blueComponent,b.blueComponent*factor,accuracy: 0.0001,file: file,line: line)
        XCTAssertEqual(a.alphaComponent,b.alphaComponent,accuracy: 0.0001,file: file,line: line)
    }
    func testRetainedDangerButtonsDimForegroundAndBackgroundOnlyWhileEnabledAndHovered() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let buttons = [HBtn("Delete",style: .danger,icon: "trash"),HBtn("",style: .danger,icon: "trash")]
        buttons[1].usesMeasuredContent = true
        let e = try event()
        for button in buttons { button.frame = NSRect(x: 0,y: 0,width: 120,height: 36) }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for button in buttons {
                for (hover,factor) in [(true,CGFloat(0.96)),(false,CGFloat(1))] {
                    if hover { button.mouseEntered(with: e) } else { button.mouseExited(with: e) }
                    try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),Theme.dangerBg.color,factor: factor)
                    try check(button.attributedTitle.attribute(.foregroundColor,at: 0,effectiveRange: nil) as? NSColor,Theme.pillErrFg.color,factor: factor)
                }
                button.mouseEntered(with: e)
            }
        }
        var fired = 0
        for button in buttons {
            button.onTap = { fired += 1 }
            button.isEnabled = false; button.mouseEntered(with: e)
            try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),Theme.dangerBg.color,factor: 1)
            XCTAssertEqual(button.alphaValue,0.45); button.performClick(nil)
            button.isEnabled = true; button.performClick(nil)
            button.mouseEntered(with: e); button.style = .gray
            try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),Theme.btnHover.color,factor: 1)
        }
        XCTAssertEqual(fired,2)
    }
    func testHoverMotionRetargetsAndHiddenDisabledReducedMotionStatesSnap() throws {
        let old = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = old; Theme.mode = mode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        Theme.appThemeID = "nordic-mist"; Theme.mode = .light; ViewEntrance.devReduceMotion = false
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 240,height: 100),styleMask: [.borderless],backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let button = HBtn("Delete",style: .danger,icon: "trash")
        button.frame = NSRect(x: 20,y: 20,width: 120,height: 36); window.contentView!.addSubview(button); window.orderFrontRegardless()
        let e = try event(), source = Theme.dangerBg.color.usingColorSpace(.sRGB)!
        let feedback = try XCTUnwrap(TactileFeedback.forView(button))
        feedback.animateAppearanceAfterEvent()
        button.mouseEntered(with: e); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
        XCTAssertNil(button.layer?.animation(forKey: "harbor-tactile-backgroundColor"))
        let during = try XCTUnwrap(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(during.redComponent,source.redComponent*0.96)
        XCTAssertLessThan(during.redComponent,source.redComponent)
        button.mouseExited(with: e)
        // Layer model samples update at 60Hz; retargeting catches up to the
        // continuous color, but must not jump back to either endpoint.
        XCTAssertEqual(try XCTUnwrap(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)?.redComponent),during.redComponent,accuracy: 0.01)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.17))
        try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),source,factor: 1)
        ViewEntrance.devReduceMotion = true; button.mouseEntered(with: e)
        try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),source,factor: 0.96)
        button.isHidden = true; button.isHidden = false
        try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),source,factor: 1)
        button.mouseEntered(with: e); button.isEnabled = false
        try check(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),source,factor: 1)
        XCTAssertEqual(button.frame,NSRect(x: 20,y: 20,width: 120,height: 36))
    }
}
