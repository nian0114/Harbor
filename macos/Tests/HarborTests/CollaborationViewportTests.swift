import XCTest
import CoreGraphics
@testable import HarborKit

final class CollaborationViewportTests:XCTestCase {
    func testPointerAnchoredZoomAndPanKeepWorldCoordinatesAtBothLimits() {
        var viewport=CollaborationViewport(); viewport.pan = .init(x:137,y:-63)
        let anchor=CGPoint(x:512,y:340),point=viewport.world(anchor)
        for factor:CGFloat in [0.5,0.1,100,0.75,1.1] {
            viewport.scale(factor,around:anchor)
            XCTAssertEqual(viewport.world(anchor).x,point.x,accuracy:0.000001)
            XCTAssertEqual(viewport.world(anchor).y,point.y,accuracy:0.000001)
            XCTAssertTrue((0.22...1.8).contains(viewport.zoom))
            XCTAssertEqual(viewport.screen(point).x,anchor.x,accuracy:0.000001)
        }
    }
    func testFitCentersNegativeContentAndRefitsWhenDrawerChangesViewport() {
        var viewport=CollaborationViewport(); let content=CGRect(x:-300,y:-200,width:1300,height:900)
        for width:CGFloat in [1400,1080,700,1400] {
            viewport.fit(content,in:.init(width:width,height:800))
            let center=viewport.screen(.init(x:content.midX,y:content.midY))
            XCTAssertEqual(center.x,width/2,accuracy:0.000001); XCTAssertEqual(center.y,400,accuracy:0.000001)
        }
    }
}
