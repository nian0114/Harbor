import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostModeSkinTests: XCTestCase {
    private func pixels(_ image: NSImage) throws -> Data {
        let view = NSImageView(image: image)
        view.frame = NSRect(x: 0,y: 0,width: 16,height: 16)
        let canvas = try XCTUnwrap(UICaptureBitmap(width: 16,height: 16))
        canvas.paint(view,in: view.bounds)
        return try XCTUnwrap(canvas.png)
    }
    func testRetainedModeIconUsesSelectedHoverAndIdleRolesWithoutChangingAction() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let button = HostModeButton(icon: "list",title: "List")
        button.frame = NSRect(x: 0,y: 0,width: 32,height: 30)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,
            modifierFlags: [],timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
        let action = NSSelectorFromString("toggle:")
        button.action = action
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (selected,hovered,role) in [(false,false,"text2"),(false,true,"text"),(true,true,"blue"),(true,false,"blue")] {
                button.selected = selected
                if hovered { button.mouseEntered(with: event) } else { button.mouseExited(with: event) }
                XCTAssertEqual(try pixels(XCTUnwrap(button.image)),try pixels(hbIcon("list",size: 16,tint: Theme.c(role).color)),"\(skin.id): \(role)")
                XCTAssertEqual(button.frame.size,NSSize(width: 32,height: 30))
                XCTAssertEqual(button.action,action)
            }
            button.selected = false; button.mouseEntered(with: event)
        }
        // A retained hovered control must not keep the old skin or hover after hiding.
        Theme.appThemeID = "nordic-mist"; Theme.mode = .light; Theme.reapply()
        XCTAssertEqual(try pixels(XCTUnwrap(button.image)),try pixels(hbIcon("list",size: 16,tint: Theme.text.color)))
        button.isHidden = true
        XCTAssertFalse(button.hovered)
        button.isHidden = false
        XCTAssertEqual(try pixels(XCTUnwrap(button.image)),try pixels(hbIcon("list",size: 16,tint: Theme.text2.color)))
    }
}
