import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class VaultStatusStyleTests: XCTestCase {
    private func fields(_ view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
    }
    private func assertColor(_ color: NSColor?, _ expected: Theme.RGBA,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try XCTUnwrap(color?.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(color.redComponent, expected.r, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(color.greenComponent, expected.g, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(color.blueComponent, expected.b, accuracy: 0.0001, file: file, line: line)
    }
    func testPillUsesSemanticColorsAtCreationUpdateAndThemeRefresh() throws {
        let oldID = Theme.appThemeID,oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let pill = VPill("fixture",kind:.on)
        let label = try XCTUnwrap(fields(pill).first)
        let dot = try XCTUnwrap((pill.subviews.first as? NSStackView)?.arrangedSubviews.first)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            pill.setText("success",kind:.on)
            try assertColor(label.textColor,skin.color("green-text"))
            try assertColor(dot.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)),skin.color("green-text"))
            XCTAssertEqual(pill.layer?.backgroundColor,skin.color("green-soft").color.cgColor)
            pill.setText("failure",kind:.err)
            try assertColor(label.textColor,skin.color("red-text"))
            XCTAssertEqual(pill.layer?.backgroundColor,skin.color("red-soft").color.cgColor)
            pill.setText("off",kind:.off)
            try assertColor(label.textColor,skin.color("text-3"))
            XCTAssertEqual(pill.layer?.backgroundColor,skin.color("surface-3").color.cgColor)
            try assertColor(hbTagLabel("tunnel",green:true).textColor,skin.color("green-text"))
        }
    }
    func testBannerRecolorsWhenSwitchingBetweenLightSkinsWithoutRelayout() throws {
        let oldID = Theme.appThemeID,oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let target = NSResponder()
        let banner = E2eeBannerView(title:"Encryption fixture",subtitle:"Fixture details",actionTitle:"Recovery",target:target,action:#selector(NSResponder.cancelOperation(_:)))
        let gradient = try XCTUnwrap(banner.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(gradient.colors as? [CGColor],[skin.color("green-soft").color.cgColor,skin.color("accent-soft").color.cgColor])
            XCTAssertEqual(banner.layer?.borderColor,skin.color("green-border").color.cgColor)
        }
    }
    func testTOFUColorsPreserveTheGeneralAmberAndDarkPalette() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light
        let box = vHintBox("fixture", style: .amber)
        XCTAssertEqual(box.layer?.backgroundColor, Theme.RGBA(0xfff7e8).color.cgColor)
        XCTAssertEqual(box.layer?.borderColor, Theme.RGBA(0xf3ddb0).color.cgColor)
        try assertColor(fields(box).first?.textColor, .init(0x8a6116))
        XCTAssertEqual(Theme.amber, .init(0xf0a13a))
        Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(box.layer?.backgroundColor, Theme.RGBA(0x3d3524).color.cgColor)
    }
    func testSavedIconUsesTheMutedRoleWithoutChangingOrdinaryTableActions() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light
        let bookmark = VIconBtn(icon: "bookmark", kind: .bm)
        let states: [(VIconBtn,Bool,Theme.RGBA)] = [
            (bookmark,false,Theme.text3), (bookmark,true,Theme.amber), (bookmark,false,Theme.text3),
            (VIconBtn(icon:"link"),false,Theme.text2), (VIconBtn(icon:"trash",kind:.del),false,Theme.text2),
        ]
        for (button,selected,color) in states {
            button.bmOn = selected
            let context = try XCTUnwrap(CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8,
                bytesPerRow: 240, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            button.image?.draw(in: NSRect(x: 0, y: 0, width: 60, height: 60))
            NSGraphicsContext.restoreGraphicsState()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let pixel = (0..<3600).max { bytes[$0*4+3] < bytes[$1*4+3] }!
            XCTAssertEqual(bytes[pixel*4+3], 255)
            for (channel, expected) in [color.r,color.g,color.b].enumerated() {
                XCTAssertEqual(Double(bytes[pixel*4+channel]), (expected*255).rounded(), accuracy: 1)
            }
        }
    }
}
