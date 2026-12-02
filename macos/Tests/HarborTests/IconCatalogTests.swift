import XCTest
import CoreGraphics
@testable import HarborKit

final class IconCatalogTests: XCTestCase {
    func testAuditedSharedFragmentsMatchPrototype() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("prototype/app.js"))
        let regex = try NSRegularExpression(pattern: "(?m)^  ([\\w-]+): '([^']*)',")
        let text = source as NSString
        var checked = 0
        for match in regex.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            let name = text.substring(with: match.range(at: 1))
            // Back belongs to a different work package; extra AppKit chevrons
            // do not replace the prototype's canonical names.
            if name == "back" { continue }
            if let fragment = Icons.table[name] {
                XCTAssertEqual(fragment, text.substring(with: match.range(at: 2)), name)
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 38)
        XCTAssertNotNil(Icons.table["laptop"])
        for name in ["chevDown", "chev", "rows"] { XCTAssertNotNil(Icons.table[name], name) }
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
