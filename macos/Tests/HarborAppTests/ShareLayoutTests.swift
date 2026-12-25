import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShareLayoutTests: XCTestCase {
    private func snapshot(_ view: NSView, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name+".png"))
    }
    func testLongParticipantNameTruncatesBeforeUncompressedPermissionAndRemove() throws {
        let part = ShareService.Part(id: 7, name: String(repeating: "Long participant ", count: 12), device: "Android test device", guest: true, permission: HB_SHARE_VIEW)
        var removes = 0
        let row = ShareParticipantRow(part: part, last: false) { removes += 1 }
        for width: CGFloat in [476, 280] {
            row.frame = NSRect(x: 0, y: 0, width: width, height: row.intrinsicContentSize.height)
            row.layoutSubtreeIfNeeded()
            let text = row.nameLabel.alignmentRect(forFrame: row.nameLabel.frame)
            XCTAssertGreaterThanOrEqual(row.pill.frame.minX-text.maxX, 9.5)
            XCTAssertEqual(row.pill.frame.width, row.pill.intrinsicContentSize.width, accuracy: 0.5)
            XCTAssertEqual(row.removeButton.frame.maxX, width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(row.removeButton.frame.minX-row.pill.frame.maxX, 9.5)
            XCTAssertEqual(row.nameLabel.font?.pointSize, 13)
            XCTAssertEqual(row.iconName, "phone")
            XCTAssertEqual(row.removeButton.style, .danger)
            XCTAssertEqual(row.removeButton.frame.minY, 9.5, accuracy: 0.5)
            try snapshot(row, name: "component-participant-\(Int(width))")
        }
        row.removeButton.performClick(nil); XCTAssertEqual(removes, 1)
        XCTAssertEqual(ShareParticipantRow.deviceIcon("MacBook Pro"), "laptop")
        XCTAssertEqual(ShareParticipantRow.deviceIcon("unknown-id"), "monitor")
    }
    func testParticipantUpdatesPreserveTheActionAndKeyboardFocus() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        var part = ShareService.Part(id: 2, name: "Original", device: "MacBook", guest: false, permission: HB_SHARE_VIEW)
        let row = ShareParticipantRow(part: part, last: false) {}
        row.frame = NSRect(x: 0, y: 0, width: 400, height: 46); window.contentView!.addSubview(row)
        let button = row.removeButton
        XCTAssertTrue(window.makeFirstResponder(button))
        part.name = "Updated actual name · 生产设备"; part.applyMode(HB_SHARE_COLLAB)
        row.update(part: part, last: true)
        row.frame.size.height = row.intrinsicContentSize.height; row.layoutSubtreeIfNeeded()
        XCTAssertTrue(row.removeButton === button)
        XCTAssertTrue(window.firstResponder === button)
        XCTAssertTrue(row.nameLabel.toolTip!.contains("Updated actual name"))
        XCTAssertEqual(button.frame.minY,9,accuracy:0.01)
        XCTAssertEqual(row.bounds.maxY-button.frame.maxY,9,accuracy:0.01)
    }
    func testShortParticipantPermissionFollowsNameWhileNameGrowthPreservesRemoveAndFocus() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:100),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        var part=ShareService.Part(id:9,name:"Guest",device:"",guest:true,permission:HB_SHARE_VIEW)
        var removes=0
        let row=ShareParticipantRow(part:part,last:true) { removes += 1 }
        row.frame=NSRect(x:0,y:0,width:476,height:row.intrinsicContentSize.height)
        window.contentView!.addSubview(row);row.layoutSubtreeIfNeeded()
        let button=row.removeButton,buttonFrame=button.frame
        let name=row.nameLabel.alignmentRect(forFrame:row.nameLabel.frame)
        XCTAssertEqual(row.pill.frame.minX-name.maxX,10,accuracy:0.5)
        XCTAssertGreaterThan(button.frame.minX-row.pill.frame.maxX,100)
        XCTAssertTrue(window.makeFirstResponder(button))
        part.name=String(repeating:"Long participant ",count:14);part.applyMode(HB_SHARE_COLLAB)
        row.update(part:part,last:false);row.layoutSubtreeIfNeeded()
        XCTAssertEqual(button.frame.minX,buttonFrame.minX,accuracy:0.5)
        XCTAssertGreaterThanOrEqual(button.frame.minX-row.pill.frame.maxX,9.5)
        XCTAssertTrue(window.firstResponder === button)
        button.performClick(nil);XCTAssertEqual(removes,1)
    }
    func testPeerBannerUsesFixedPaletteAndKeepsLeaveVisibleWithLongRealTitle() throws {
        let banner = SharePeerBanner {}
        banner.update(title: "A long session title " + String(repeating: "remote ", count: 20), collab: false, ready: true)
        let saved = Theme.mode; defer { Theme.mode = saved; Theme.reapply() }
        for mode: Theme.Mode in [.light, .dark] {
            Theme.mode = mode; Theme.reapply()
            XCTAssertEqual(Theme.c("peerBanner"), Theme.RGBA(0x10233c))
            XCTAssertEqual(Theme.c("peerBannerFg"), Theme.RGBA(0x7db8f2))
            XCTAssertEqual(Theme.c("peerBannerLine"), Theme.RGBA(0x1c3a5e))
        }
        for width: CGFloat in [1400, 640, 320] {
            banner.frame = NSRect(x: 0, y: 0, width: width, height: banner.intrinsicContentSize.height)
            banner.layoutSubtreeIfNeeded()
            let title = banner.titleLabel.alignmentRect(forFrame: banner.titleLabel.frame)
            let status = banner.statusLabel.alignmentRect(forFrame: banner.statusLabel.frame)
            XCTAssertGreaterThanOrEqual(status.minX-title.maxX, 7.5)
            XCTAssertGreaterThanOrEqual(banner.leave.frame.minX-status.maxX, 7.5)
            let leave = banner.leave.convert(banner.leave.bounds,to:banner)
            XCTAssertEqual(banner.bounds.width-leave.maxX, 14, accuracy: 0.5)
            XCTAssertEqual(leave.midY, banner.bounds.midY+0.5, accuracy: 0.5)
            XCTAssertTrue(banner.statusLabel.stringValue.contains(L("只读")))
            try snapshot(banner, name: "component-peer-banner-\(Int(width))")
        }
        banner.update(title: "Actual title", collab: true, ready: false)
        XCTAssertEqual(banner.titleLabel.stringValue, L("正在连接共享会话…"))
        banner.update(title: "Actual title", collab: true, ready: true)
        XCTAssertEqual(banner.titleLabel.stringValue, L("正在观看 ")+"Actual title")
    }
    func testPairingInputKeepsNativeSelectionAndTextWhileApplyingTracking() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let field = SharePairingCodeField()
        field.frame = NSRect(x: 12, y: 36, width: 400, height: 24)
        field.stringValue = "123 456"; window.contentView!.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 3))
        field.applyTextStyle()
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 3))
        XCTAssertEqual(editor.string, "123 456")
        XCTAssertEqual((editor.typingAttributes[.kern] as? NSNumber)?.doubleValue, 5)
        XCTAssertEqual((editor.typingAttributes[.font] as? NSFont)?.pointSize, 17)
        editor.insertText("9", replacementRange: editor.selectedRange())
        field.applyTextStyle()
        XCTAssertEqual(editor.string, "19456")
        XCTAssertEqual(field.placeholderAttributedString?.string, "482 913")
        try snapshot(window.contentView!, name: "component-pairing-native-selection")
    }
    func testPairingDisplayFormatsActualRandomEngineCodeAtSeventeenPoints() throws {
        let key = [UInt8](repeating: 17, count: 32)
        let owner = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_owner_new("code-layout-regression", $0.baseAddress, Int32(HB_SHARE_VIEW)) })
        defer { hb_share_owner_free(owner) }
        let raw = String(cString: try XCTUnwrap(hb_share_owner_code(owner)))
        let label = SharePairingCodeLabel()
        label.setCode(raw)
        XCTAssertEqual(label.stringValue, ShareKit.codeFmt(raw))
        XCTAssertEqual(label.font?.pointSize, 17)
        XCTAssertEqual((label.attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil) as? NSNumber)?.doubleValue, 5)
        label.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        try snapshot(label, name: "component-actual-random-pairing-code")
    }
}
