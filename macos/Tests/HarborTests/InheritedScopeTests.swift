import AppKit
import HarborKit
import XCTest

final class InheritedScopeTests: XCTestCase {
    private final class DrawingProbe: NSView {
        var invalidations = 0
        override var needsDisplay: Bool {
            get { super.needsDisplay }
            set { if newValue { invalidations += 1 }; super.needsDisplay = newValue }
        }
    }

    func testChangingOneScopeOnlyInvalidatesItsDescendants() {
        let root = NSView(), row = NSView(), affected = DrawingProbe(), unrelated = DrawingProbe()
        root.addSubview(row); row.addSubview(affected); root.addSubview(unrelated)
        Theme.observeInheritedTextDrawing(in: affected)
        Theme.observeInheritedTextDrawing(in: unrelated)
        affected.invalidations = 0; unrelated.invalidations = 0
        row.hbForegroundScope = "text"
        XCTAssertGreaterThan(affected.invalidations, 0)
        XCTAssertEqual(unrelated.invalidations, 0)
        XCTAssertEqual(Theme.inheritedTextColor(in: affected), Theme.text.color)
        let count = affected.invalidations
        row.hbForegroundScope = "text"
        XCTAssertEqual(affected.invalidations, count, "Repeated row state must not redraw descendants")
        row.hbForegroundScope = nil
        XCTAssertGreaterThan(affected.invalidations, count)
        XCTAssertEqual(unrelated.invalidations, 0)
        Theme.refreshInheritedText()
        XCTAssertGreaterThan(unrelated.invalidations, 0, "Theme transitions still refresh every scope")
    }

    func testRepeatedRowReuseDoesNotScaleWithOtherTabs() {
        let row = NSView(), affected = DrawingProbe()
        row.addSubview(affected)
        Theme.observeInheritedTextDrawing(in: affected)
        let otherTabs = (0..<400).map { _ -> DrawingProbe in
            let view = DrawingProbe()
            Theme.observeInheritedTextDrawing(in: view)
            return view
        }
        affected.invalidations = 0
        otherTabs.forEach { $0.invalidations = 0 }
        for step in 0..<80 {
            row.hbForegroundScope = step.isMultiple(of: 2) ? "text" : nil
            // AppKit repeats selected state as recycled rows reattach.
            row.hbForegroundScope = row.hbForegroundScope
        }
        let count = otherTabs.reduce(0) { $0 + $1.invalidations }
        print("80 row scope changes + 80 repeated states, 400 unrelated views: \(count) unrelated redraws")
        XCTAssertEqual(affected.invalidations, 80)
        XCTAssertEqual(count, 0)
    }
}
