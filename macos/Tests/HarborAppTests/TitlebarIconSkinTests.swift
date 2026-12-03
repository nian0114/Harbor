import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TitlebarIconSkinTests: XCTestCase {
    private func pixels(_ image: NSImage) throws -> Data {
        let view = NSImageView(image: image)
        view.frame = NSRect(origin: .zero,size: image.size)
        let canvas = try XCTUnwrap(UICaptureBitmap(width: Int(image.size.width),height: Int(image.size.height)))
        canvas.paint(view,in: view.bounds)
        return try XCTUnwrap(canvas.png)
    }
    func testBellPaintsHoverRoleAcrossRetainedSkinsAndClearsOnHide() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let bell = TitlebarIconButton(frame: NSRect(x: 0,y: 0,width: 33,height: 30))
        bell.iconName = "bell"; bell.highlightsForegroundOnHover = true
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,
            modifierFlags: [],timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for hovered in [false,true] {
                if hovered { bell.mouseEntered(with: event) } else { bell.mouseExited(with: event) }
                let role = hovered ? "titlebarTabText" : "titlebarText"
                XCTAssertEqual(try pixels(XCTUnwrap(bell.image)),try pixels(hbIcon("bell",size: 17,tint: Theme.c(role).color)),skin.id)
            }
            bell.isEnabled = false
            XCTAssertEqual(try pixels(XCTUnwrap(bell.image)),try pixels(hbIcon("bell",size: 17,tint: Theme.titlebarText.color)))
            bell.isEnabled = true
        }
        Theme.appThemeID = "nordic-mist"; Theme.mode = .light; Theme.reapply()
        XCTAssertEqual(try pixels(XCTUnwrap(bell.image)),try pixels(hbIcon("bell",size: 17,tint: Theme.c("titlebarTabText").color)))
        bell.isHidden = true; bell.isHidden = false
        XCTAssertEqual(try pixels(XCTUnwrap(bell.image)),try pixels(hbIcon("bell",size: 17,tint: Theme.titlebarText.color)))
        XCTAssertEqual(bell.frame.size,NSSize(width: 33,height: 30))
    }
}
