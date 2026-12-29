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
        let actions = warning.arrangedSubviews.compactMap { $0 as? HBtn }
        XCTAssertEqual(actions.map { $0.style },[.primary,.gray])
        XCTAssertEqual(actions.first?.icon,"refresh")
        XCTAssertTrue(waiting.arrangedSubviews.last is TBtn)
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
            XCTAssertEqual(actions.first?.layer?.backgroundColor,Theme.blue.color.cgColor,skin.id)
            XCTAssertEqual(actions.last?.layer?.backgroundColor,Theme.btn.color.cgColor,skin.id)
            XCTAssertEqual(label.textColor,Theme.text.color)
            XCTAssertEqual(tile.layer?.backgroundColor,Theme.amber.withAlpha(0.22).color.cgColor)
            XCTAssertNotEqual(pending.layer?.backgroundColor,crash.layer?.backgroundColor)
        }
        for row in [warning,waiting] {
            for button in row.arrangedSubviews.compactMap({ $0 as? NSButton }) { button.performClick(nil) }
        }
        XCTAssertEqual([recovered,ignored,connected],[1,1,1])
    }

    private final class TestWindow: NSWindow {
        var presented = false
        override var isVisible: Bool { presented }
    }
    func testOnlyFirstVisibleCrashEntersAndReducedMotionConsumesEntrance() throws {
        let saved = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = saved }
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:640,height:140),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func mount(_ bar:SessionRecoveryBar) {
            window.contentView!.addSubview(bar)
            bar.frame = NSRect(x:0,y:0,width:640,height:bar.intrinsicContentSize.height)
            bar.enterIfVisible()
        }
        let crash = SessionRecoveryBar(message:"3",recover:{},ignore:{})
        mount(crash)
        let layer = try XCTUnwrap(crash.layer)
        XCTAssertNil(layer.animation(forKey:"harbor-entrance"))
        window.presented = true
        crash.enterIfVisible()
        if !ViewEntrance.reduceMotion {
            let group = try XCTUnwrap(layer.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
            XCTAssertEqual(group.duration,0.2)
            let animations = try XCTUnwrap(group.animations as? [CABasicAnimation])
            XCTAssertEqual(animations.first { $0.keyPath == "opacity" }?.fromValue as? Int,0)
            let movement = try XCTUnwrap(animations.first { $0.keyPath == "transform" }?.fromValue as? NSValue)
            XCTAssertEqual(movement.caTransform3DValue.m42,-8)
        }
        ViewEntrance.cancel(in:crash)
        crash.updateMessage("2"); crash.enterIfVisible()
        XCTAssertNil(layer.animation(forKey:"harbor-entrance"))
        let pending = SessionRecoveryBar.pending(message:"Waiting",count:2) {}
        mount(pending); XCTAssertNil(pending.layer?.animation(forKey:"harbor-entrance"))
        ViewEntrance.devReduceMotion = true
        let reduced = SessionRecoveryBar(message:"1",recover:{},ignore:{})
        mount(reduced); XCTAssertNil(reduced.layer?.animation(forKey:"harbor-entrance"))
        ViewEntrance.devReduceMotion = false; reduced.enterIfVisible()
        XCTAssertNil(reduced.layer?.animation(forKey:"harbor-entrance"))
    }
}
