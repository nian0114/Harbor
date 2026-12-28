import XCTest
import CoreGraphics
@testable import HarborKit

final class IconCatalogTests: XCTestCase {
    func testAuditedSharedFragmentsMatchPrototype() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("prototype/app.js"))
        let regex = try NSRegularExpression(pattern: "(?m)^  ([\\w-]+): '(<[^']+>)',?$")
        let text = source as NSString
        let aliases = ["arrowUp": "up", "arrowDown": "down", "more": "dots"]
        var checked = Set<String>()
        for match in regex.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            let name = text.substring(with: match.range(at: 1))
            if name == "battery" || name == "wifi" { continue }
            let key = aliases[name] ?? name
            XCTAssertEqual(Icons.table[key], text.substring(with: match.range(at: 2)), name)
            checked.insert(key)
        }
        XCTAssertGreaterThanOrEqual(checked.count, 78)
        for key in ["keyboard", "arrowRight", "minus", "play", "bolt", "back", "up", "down", "dots"] {
            XCTAssertTrue(checked.contains(key), key)
        }
        XCTAssertEqual(Icons.table["chevron-l"], #"<path d="m15 6-6 6 6 6"/>"#)
        XCTAssertNotNil(Icons.table["laptop"])
        for name in ["chevDown", "chev", "rows"] { XCTAssertNotNil(Icons.table[name], name) }
    }

    func testEllipseGeometryAndPaint() throws {
        let icon = IconPath(svgFragment: #"<ellipse cx="9" cy="8" rx="3.5" ry="2" fill="currentColor" stroke="none"/>"#)
        let sub = try XCTUnwrap(icon.subs.first)
        XCTAssertEqual(sub.path.boundingBoxOfPath, CGRect(x: 5.5, y: 6, width: 7, height: 4))
        XCTAssertTrue(sub.fill)
        XCTAssertFalse(sub.stroke)
        for radii in [#"rx="0" ry="1""#, #"rx="1" ry="-1""#, #"rx="1""#, #"rx="inf" ry="1""#] {
            XCTAssertTrue(IconPath(svgFragment: "<ellipse \(radii)/>").subs.isEmpty)
        }
    }

    func testLinuxAvatarHasBothBodyContours() throws {
        let linux = Icons.icon("linux")
        XCTAssertEqual(linux.subs.count, 5)
        XCTAssertEqual(linux.subs.prefix(2).map { $0.path.boundingBoxOfPath }, [
            CGRect(x: 6, y: 7, width: 12, height: 14), CGRect(x: 9, y: 11, width: 6, height: 8)
        ])
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8,
            bytesPerRow: 24, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setStrokeColor(gray: 1, alpha: 1)
        linux.draw(in: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        // Bitmap rows run top-down. Sample at y = 14.5, near both ellipse centers.
        let row = (24 - 15) * context.bytesPerRow
        for x in [6, 9, 14, 17] { XCTAssertGreaterThan(pixels[row + x], 128, "x = \(x)") }
        XCTAssertEqual(pixels[row + 12], 0)
    }

    func testStrokeWidthAndDashesReachTheActualRaster() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 240, height: 240,
            bitsPerComponent: 8, bytesPerRow: 960, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 10, y: 10)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        IconPath(svgFragment: "<path d=\"M2 12H22\" stroke-dasharray=\"4 4\"/>").draw(in: context)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> Double { Double(bytes[y*960+x*4+3])/255 }
        XCTAssertEqual(alpha(40, 120), 1)
        XCTAssertEqual(alpha(80, 120), 0)
        XCTAssertEqual(alpha(120, 120), 1)
        let thickness = (0..<240).reduce(0.0) { $0 + alpha(120, $1) }
        XCTAssertEqual(thickness, 17, accuracy: 0.1)
    }
}
