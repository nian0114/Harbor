import XCTest
import CoreGraphics
@testable import HarborKit

final class IconGeometryTests: XCTestCase {
    private func path(_ d: String) -> CGPath { IconPath(svgFragment: "<path d=\"\(d)\"/>").subs[0].path }
    private func curves(_ p: CGPath) -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        p.applyWithBlock { element in
            switch element.pointee.type {
            case .addCurveToPoint: result.append(Array(UnsafeBufferPointer(start: element.pointee.points, count: 3)))
            case .addQuadCurveToPoint: result.append(Array(UnsafeBufferPointer(start: element.pointee.points, count: 2)))
            default: break
            }
        }
        return result
    }
    func testSmallArcSweepAndRelativeEndpoints() {
        let upper = path("M0 0A5 5 0 0 1 10 0"), lower = path("M0 0A5 5 0 0 0 10 0")
        XCTAssertEqual(upper.boundingBoxOfPath.minY, -5, accuracy: 0.001)
        XCTAssertEqual(lower.boundingBoxOfPath.maxY, 5, accuracy: 0.001)
        XCTAssertEqual(curves(upper).count, 2)
        XCTAssertEqual(path("m10 10a5 5 0 0 1 10 0").currentPoint, CGPoint(x: 20, y: 10))
    }
    func testLargeArcUsesBothFlagsRatherThanAFullCircle() {
        let p = path("M0 0A10 10 0 1 1 10 0")
        XCTAssertGreaterThan(p.boundingBoxOfPath.width, 19.9)
        XCTAssertGreaterThan(p.boundingBoxOfPath.height, 18)
        XCTAssertLessThan(p.boundingBoxOfPath.height, 19)
        XCTAssertEqual(p.currentPoint, CGPoint(x: 10, y: 0))
        XCTAssertEqual(curves(p).count, 4)
    }
    func testRotatedEllipticalQuarterArc() {
        let p = path("M17.6568542495 17.6568542495 A8 4 45 0 1 9.1715728753 14.8284271247")
        let c = curves(p)
        guard c.count == 1 else { return XCTFail("Expected one cubic quarter ellipse") }
        let start = CGPoint(x: 17.6568542495, y: 17.6568542495)
        let mid = CGPoint(x: (start.x + 3*c[0][0].x + 3*c[0][1].x + c[0][2].x)/8,
                          y: (start.y + 3*c[0][0].y + 3*c[0][1].y + c[0][2].y)/8)
        XCTAssertEqual(mid.x, 14, accuracy: 0.001)
        XCTAssertEqual(mid.y, 18, accuracy: 0.001)
    }
    func testTooSmallAndNegativeRadiiAreNormalized() {
        XCTAssertEqual(path("M0 0A1 1 0 0 1 10 0").boundingBoxOfPath.minY, -5, accuracy: 0.001)
        XCTAssertEqual(path("M0 0A-5 -5 0 0 1 10 0").boundingBoxOfPath.minY, -5, accuracy: 0.001)
    }
    func testDegenerateArcAndAdjacentFlags() {
        XCTAssertTrue(curves(path("M0 0A0 5 0 0 1 10 0")).isEmpty)
        XCTAssertEqual(path("M2 3A5 5 0 1 1 2 3").currentPoint, CGPoint(x: 2, y: 3))
        XCTAssertEqual(curves(path("M0 0A5 5 0 0110 0")).count, 2)
    }
    func testExplicitSmoothCubicReflectsThePreviousCubicControl() {
        let c = curves(path("M0 0C1 2 3 4 5 6S7 8 9 10"))
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c.last?.first, CGPoint(x: 7, y: 8))
        let relative = curves(path("M0 0c1 2 3 4 5 6s2 2 4 4"))
        XCTAssertEqual(relative.last?.first, CGPoint(x: 7, y: 8))
    }
    func testSmoothQuadraticAndCubicControlFamiliesStaySeparate() {
        let c = curves(path("M0 0Q1 2 3 4T5 6C6 7 8 9 10 11T12 13"))
        XCTAssertEqual(c.count, 4)
        XCTAssertEqual(c[1].first, CGPoint(x: 5, y: 6))
        XCTAssertEqual(c.last?.first, CGPoint(x: 10, y: 11))
    }
    func testOtherCommandsResetReflectionAndMovetoRepeatsAsLines() {
        let c = curves(path("M0 0C1 2 3 4 5 6L7 8S9 10 11 12"))
        XCTAssertEqual(c.last?.first, CGPoint(x: 7, y: 8))
        XCTAssertEqual(path("m1 2 3 4 5 6").currentPoint, CGPoint(x: 9, y: 12))
    }
    func testCompactDecimalsExponentsAndWhitespace() {
        XCTAssertEqual(path("M1.2.3\tL2e1\r\n-3e-1").currentPoint, CGPoint(x: 20, y: -0.3))
    }
    func testExplicitFillNoneDoesNotBecomeFilled() {
        XCTAssertFalse(IconPath(svgFragment: "<path fill=\"none\" d=\"M0 0L1 1\"/>").subs[0].fill)
    }
    func testDashListsAndSiblingStrokeReset() {
        let ubuntu = Icons.icon("ubuntu")
        XCTAssertEqual(ubuntu.subs[0].dash, [11.5, 5.7])
        XCTAssertTrue(ubuntu.subs[1].dash.isEmpty)
        XCTAssertFalse(ubuntu.subs[1].stroke)
        let odd = IconPath(svgFragment: "<path d=\"M0 0L20 0\" stroke-dasharray=\"2,3,4\" stroke-dashoffset=\"1\"/>")
        XCTAssertEqual(odd.subs[0].dash, [2,3,4,2,3,4])
        XCTAssertEqual(odd.subs[0].dashOffset, 1)
        XCTAssertTrue(IconPath(svgFragment: "<circle r=\"3\" stroke-dasharray=\"-1 2\"/>").subs[0].dash.isEmpty)
    }
    func testMalformedInputTerminatesAndAttributeNamesStayDistinct() {
        XCTAssertEqual(path("M1 2z3").currentPoint, CGPoint(x: 1, y: 2))
        XCTAssertEqual(path("M1 2X3").currentPoint, CGPoint(x: 1, y: 2))
        let rect = IconPath(svgFragment: "<rect rx=\"2\" width=\"10\" height=\"12\"/>").subs[0].path
        XCTAssertEqual(rect.boundingBoxOfPath.minX, 0)
    }
}
