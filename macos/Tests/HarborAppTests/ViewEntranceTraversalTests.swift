import AppKit
import QuartzCore
import XCTest
@testable import Harbor

final class ViewEntranceTraversalTests: XCTestCase {
    private final class ProbeLayer: CALayer {
        var visits = 0
        override var sublayers: [CALayer]? {
            get { visits += 1; return super.sublayers }
            set { super.sublayers = newValue }
        }
    }
    private final class ProbeView: NSView {
        let backing = ProbeLayer()
        override var layer: CALayer? { get { backing } set {} }
    }
    func testDeepBackingLayersAndMasksAreVisitedOnce() {
        let views = (0..<32).map { _ in ProbeView() }
        for index in 1..<views.count {
            views[index-1].addSubview(views[index])
            views[index-1].backing.addSublayer(views[index].backing)
        }
        let mask = ProbeLayer()
        views[12].backing.mask = mask
        views.forEach { $0.backing.visits = 0 }; mask.visits = 0
        ViewEntrance.cancel(in: views[0])
        XCTAssertEqual(views.map { $0.backing.visits }, [Int](repeating: 1, count: 32))
        XCTAssertEqual(mask.visits, 1)
    }
    func testLayerlessContainerStillCleansDetachedBackingRoots() {
        let root = NSView(), child = ProbeView()
        root.addSubview(child); child.backing.visits = 0
        ViewEntrance.cancel(in: root)
        XCTAssertEqual(child.backing.visits, 1)
    }
}
