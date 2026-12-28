import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerARecoveryTests: XCTestCase {
    func testCrashAndPendingKeepSeparateGeometryColorsAndActions() throws {
        let mode = Theme.mode, theme = Theme.appThemeID
        defer { Theme.mode = mode; Theme.appThemeID = theme; Theme.reapply() }
        var recovered = 0, ignored = 0, connected = 0
        let crash = SessionRecoveryBar(message:"Recover?",recover:{ recovered += 1 },ignore:{ ignored += 1 })
        let pending = SessionRecoveryBar.pending(message:"Waiting",count:2) { connected += 1 }
        let root = NSView(frame:NSRect(x:0,y:0,width:640,height:200))
        for (i,bar) in [crash,pending].enumerated() {
            root.addSubview(bar)
            bar.frame = NSRect(x:0,y:CGFloat(i)*70,width:640,height:bar.intrinsicContentSize.height)
        }
        root.layoutSubtreeIfNeeded()
        func row(_ bar:SessionRecoveryBar) throws -> NSStackView {
            try XCTUnwrap(bar.subviews.compactMap { $0 as? NSStackView }.first)
        }
        let warning = try row(crash), waiting = try row(pending)
        let tile = try XCTUnwrap(warning.arrangedSubviews.first)
        XCTAssertEqual(tile.frame.size,NSSize(width:24,height:24))
        XCTAssertEqual(warning.frame.minX,16); XCTAssertEqual(waiting.frame.minX,14)
        let label = try XCTUnwrap(warning.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(label.font?.pointSize,12.5)
        XCTAssertEqual(waiting.arrangedSubviews.compactMap { ($0 as? NSTextField)?.font?.pointSize },[12])
        let line = try XCTUnwrap(crash.subviews.first { $0 !== warning })
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (view,base,amount) in [(crash as NSView,"card",0.14),(line,"line",0.42)] {
                let color = try XCTUnwrap(view.layer?.backgroundColor?.components)
                let bg = skin.color(base), amber = skin.color("amber")
                for (component,(x,y)) in zip(color,zip([bg.r,bg.g,bg.b],[amber.r,amber.g,amber.b])) {
                    XCTAssertEqual(Double(component),x*(1-amount)+y*amount,accuracy:0.0001,skin.id)
                }
            }
            XCTAssertEqual(label.textColor,Theme.text.color)
            XCTAssertEqual(tile.layer?.backgroundColor,Theme.amber.withAlpha(0.22).color.cgColor)
            XCTAssertNotEqual(pending.layer?.backgroundColor,crash.layer?.backgroundColor)
        }
        for row in [warning,waiting] {
            for button in row.arrangedSubviews.compactMap({ $0 as? TBtn }) { button.performClick(nil) }
        }
        XCTAssertEqual([recovered,ignored,connected],[1,1,1])
    }
}
