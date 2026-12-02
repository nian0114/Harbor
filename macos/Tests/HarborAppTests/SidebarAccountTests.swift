import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class SidebarAccountTests: XCTestCase {
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    func testServicePresentationPreservesRealStatusAndSemanticColorsAcrossThemes() {
        let old=Theme.mode; defer { Theme.mode=old; Theme.reapply() }
        let chip=SidebarAccountChip(frame: NSRect(x: 0,y: 0,width: 179,height: 60))
        let cases: [(SyncService.State,String,String)] = [(.idle,"Synced fixture","greenPillFg"),
            (.syncing,"Working fixture","blue"),(.offline,"Retry fixture","amber"),(.error,"Actual error fixture","pillErrFg")]
        for (state,status,token) in cases {
            let value=SidebarAccountPresentation(state: state,email: "person@example.invalid",status: status)
            chip.apply(value)
            XCTAssertEqual(chip.nameLabel.stringValue,"person@example.invalid")
            XCTAssertTrue(chip.statusLabel.stringValue.contains(status))
            XCTAssertTrue(chip.statusLabel.stringValue.contains("E2EE"))
            XCTAssertEqual(chip.avatar.letter,"P")
            for mode: Theme.Mode in [.light,.dark] {
                Theme.mode=mode; Theme.reapply()
                XCTAssertEqual(chip.statusLabel.textColor,Theme.c(token).color)
            }
        }
        chip.apply(SidebarAccountPresentation(state: .signedOut,email: "stale@example.invalid",status: "Stale error"))
        XCTAssertEqual(chip.statusLabel.stringValue,L("未登录 · 点击登录"))
        XCTAssertFalse(chip.nameLabel.stringValue.contains("stale")); XCTAssertNil(chip.avatar.letter)
        XCTAssertEqual(chip.statusLabel.textColor,Theme.text3.color)
    }
    func testLongAccountCopyTruncatesInsideTheChipAndSurvivesCompactRoundTrips() throws {
        let parent=NSView(frame: NSRect(x: 0,y: 0,width: 240,height: 200))
        let chip=SidebarAccountChip(frame: NSRect(x: 10,y: 20,width: 179,height: 60)); parent.addSubview(chip)
        let email=String(repeating: "long-account-",count: 12)+"@example.invalid"
        let message=String(repeating: "Actual retry detail ",count: 10)
        chip.apply(SidebarAccountPresentation(state: .offline,email: email,status: message))
        for compact in [false,true,false] {
            chip.compact=compact; chip.frame.size=NSSize(width: compact ? 41 : 179,height: chip.intrinsicContentSize.height); settle(parent)
            XCTAssertEqual(chip.nameLabel.stringValue,email)
            XCTAssertTrue(chip.toolTip?.contains(message) ?? false)
            XCTAssertEqual(chip.nameLabel.isHidden,compact); XCTAssertEqual(chip.statusLabel.isHidden,compact)
            XCTAssertEqual(chip.avatar.frame.size,NSSize(width: 26,height: 26))
            if compact { XCTAssertEqual(chip.avatar.frame.midX,chip.bounds.midX) }
            else {
                for label in [chip.nameLabel,chip.statusLabel] {
                    XCTAssertEqual(label.lineBreakMode,.byTruncatingTail)
                    XCTAssertTrue(chip.bounds.contains(label.frame))
                    let point=label.convert(NSPoint(x: label.bounds.midX,y: label.bounds.midY),to: parent)
                    XCTAssertTrue(chip.hitTest(point) === chip)
                }
            }
        }
        let event=try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,modifierFlags: [],
            timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
        chip.mouseEntered(with: event)
        XCTAssertEqual(chip.layer?.backgroundColor,Theme.hover.color.cgColor)
        XCTAssertEqual(chip.layer?.cornerRadius,8)
        XCTAssertTrue(chip.layer?.animationKeys()?.isEmpty ?? true)
        chip.mouseExited(with: event); XCTAssertNil(chip.layer?.backgroundColor)
    }
    func testAvatarGradientRunsFromBlueTopLeftToPurpleBottomRight() throws {
        let avatar=SidebarAvatar(frame: NSRect(x: 0,y: 0,width: 26,height: 26)); avatar.letter="N"
        let canvas=try XCTUnwrap(UICaptureBitmap(width: 26,height: 26)); canvas.paint(avatar,in: avatar.bounds)
        let image=try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
        let topLeft=try XCTUnwrap(image.colorAt(x: 6,y: 6)?.usingColorSpace(.sRGB))
        let bottomRight=try XCTUnwrap(image.colorAt(x: 19,y: 19)?.usingColorSpace(.sRGB))
        XCTAssertLessThan(topLeft.redComponent,bottomRight.redComponent)
        XCTAssertGreaterThan(topLeft.greenComponent,bottomRight.greenComponent)
        XCTAssertEqual(topLeft.blueComponent,1,accuracy: 0.01)
        XCTAssertEqual(bottomRight.blueComponent,1,accuracy: 0.01)
    }
}
