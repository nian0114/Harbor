import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AccountLayoutTests: XCTestCase {
    private func snapshot(_ view: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name+".png"))
    }
    private func words() -> [String] {
        var entropy = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        var buffer = [CChar](repeating: 0, count: 512)
        XCTAssertEqual(hb_bip39_encode(&entropy, &buffer, buffer.count), 0)
        return SyncKit.splitWords(String(cString: buffer))
    }
    func testLongDeviceNamesKeepBadgeAndRevokeTargetVisible() throws {
        let name = String(repeating: "Long device ", count: 15)
        let json = try JSONSerialization.data(withJSONObject: ["devices": [
            ["id":"one", "name":name, "platform":"macos", "current":true],
            ["id":"two", "name":"生产设备 · "+name, "platform":"android", "last_seen":1760000000000]]])
        let devices = SyncKit.parseDevices(String(decoding: json, as: UTF8.self))
        var calls = 0
        for device in devices {
            let row = AccountDeviceRow(device: device, last: false) { calls += 1 }
            for width: CGFloat in [560,280] {
                row.frame = NSRect(x:0,y:0,width:width,height:row.intrinsicContentSize.height); row.layoutSubtreeIfNeeded()
                XCTAssertEqual(row.icon.frame.size, NSSize(width:20,height:20))
                let nameFrame = row.nameLabel.alignmentRect(forFrame: row.nameLabel.frame)
                XCTAssertEqual(nameFrame.minX-row.icon.frame.maxX,11,accuracy:0.5)
                XCTAssertEqual(row.nameLabel.font?.pointSize,13)
                XCTAssertEqual(row.detailLabel.font?.pointSize,11.5)
                XCTAssertEqual(row.nameLabel.toolTip,device.name)
                if let tag = row.currentTag { XCTAssertGreaterThanOrEqual(tag.frame.minX-nameFrame.maxX,5.5) }
                if let button = row.revoke {
                    XCTAssertEqual(button.frame.maxX,width,accuracy:0.5)
                    XCTAssertGreaterThanOrEqual(button.frame.minX-nameFrame.maxX,10.5)
                    button.performClick(nil)
                }
                try snapshot(row,"component-device-\(device.id)-\(Int(width))")
            }
        }
        XCTAssertEqual(calls,2)
        XCTAssertEqual(Theme.light["accountRowLine"],Theme.RGBA(0xf0f3f6))
    }
    func testScopesKeepTheActualStateAndUnsupportedHistoryDisabled() throws {
        var calls = 0
        let row = AccountScopeRow(title:L("主机"),key:"hosts",on:true,last:false) { _ in calls += 1 }
        row.frame = NSRect(x:0,y:0,width:280,height:39); row.layoutSubtreeIfNeeded()
        XCTAssertEqual(row.toggle.frame,NSRect(x:242,y:9,width:38,height:22))
        XCTAssertEqual(row.label.font?.pointSize,13)
        XCTAssertTrue(row.toggle.isOn)
        let history = AccountScopeRow(title:L("终端历史（仅本机）"),key:"history",on:false,enabled:false,last:true) { _ in XCTFail("Unsupported scope enabled") }
        XCTAssertEqual(history.intrinsicContentSize.height,38)
        XCTAssertFalse(history.toggle.isEnabled); XCTAssertFalse(history.toggle.isOn)
        XCTAssertFalse(SyncService.shared.setScope("unsupported-history-fixture",true))
        XCTAssertFalse(SyncService.shared.scopeGet("unsupported-history-fixture"))
        XCTAssertEqual(calls,0)
        try snapshot(row,"component-scope")
    }
    func testRecoveryCopyUsesTheActualPasteboardResultAndThreeDistinctWordsGateDismissal() throws {
        let words = words(); XCTAssertEqual(words.count,24)
        let pb = NSPasteboard(name:.init("HarborRecoveryTest-"+UUID().uuidString))
        defer { pb.releaseGlobally() }
        let dialog = RecoveryWordsDialog(words:words) { value in pb.clearContents(); return pb.setString(value,forType:.string) }
        dialog.copyWords()
        XCTAssertEqual(pb.string(forType:.string),words.joined(separator:" "))
        XCTAssertEqual(dialog.feedback.stringValue,L("恢复码已复制到剪贴板，请离线妥善保存。"))
        XCTAssertFalse(dialog.modal.permitsDismissal?(false) ?? true)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:480),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        var completed = false
        dialog.present(in:window) { completed = true }
        for _ in 0..<8 { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01)) }
        try snapshot(dialog.modal,"component-recovery-words")
        XCTAssertLessThanOrEqual(dialog.modal.bounds.height,412)
        dialog.beginConfirmation()
        XCTAssertEqual(Set(dialog.positions).count,3)
        XCTAssertTrue(dialog.wordBox.label.stringValue.isEmpty)
        dialog.entries.forEach { $0.stringValue = "incorrect-fixture" }; dialog.check()
        XCTAssertFalse(dialog.confirmed); XCTAssertFalse(completed)
        XCTAssertEqual(dialog.feedback.stringValue,L("词不匹配，请核对恢复码"))
        for (entry,index) in zip(dialog.entries,dialog.positions) { entry.stringValue = " "+words[index].uppercased()+" " }
        dialog.check()
        XCTAssertTrue(dialog.confirmed); XCTAssertTrue(completed)
        XCTAssertTrue(dialog.words.isEmpty); XCTAssertTrue(dialog.entries.isEmpty); XCTAssertTrue(dialog.positions.isEmpty)
        let failure = RecoveryWordsDialog(words:words) { _ in false }
        failure.copyWords(); XCTAssertEqual(failure.feedback.stringValue,L("复制失败，请离线抄写恢复码。"))
        let malformed = RecoveryWordsDialog(words:["invalid"])
        malformed.beginConfirmation(); XCTAssertTrue(malformed.positions.isEmpty)
    }
    func testE2eeSubtitleWrapsAtEighteenPointsWithoutClippingTheAction() throws {
        let target = NSResponder()
        let banner = E2eeBannerView(title:L("端到端加密同步已开启 — 服务端零知识"), subtitle:String(repeating:"Actual encryption detail ",count:10), actionTitle:L("恢复码"),target:target,action:#selector(NSResponder.cancelOperation(_:)))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:560,height:300),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        banner.translatesAutoresizingMaskIntoConstraints = false; window.contentView!.addSubview(banner)
        let width = banner.widthAnchor.constraint(equalToConstant:560)
        NSLayoutConstraint.activate([width,banner.leadingAnchor.constraint(equalTo:window.contentView!.leadingAnchor),banner.topAnchor.constraint(equalTo:window.contentView!.topAnchor)])
        func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap { descendants($0) } }
        for value:CGFloat in [560,320] {
            width.constant = value
            for _ in 0..<8 { window.contentView!.layoutSubtreeIfNeeded() }
            let label = try XCTUnwrap(descendants(banner).compactMap { $0 as? VWrappingLabel }.first { $0.font?.pointSize == 12 })
            let style = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
            XCTAssertEqual(style.minimumLineHeight,18); XCTAssertEqual(style.maximumLineHeight,18)
            XCTAssertGreaterThan(label.bounds.height,18)
            XCTAssertLessThanOrEqual(label.convert(label.bounds,to:banner).maxX,value-18)
            try snapshot(banner,"component-e2ee-\(Int(value))")
        }
    }
    func testRecoverySheetRetainsItsControllerUntilConfirmation() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:480),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let words = words()
        var dialog:RecoveryWordsDialog? = RecoveryWordsDialog(words:words)
        weak var lifetime = dialog
        var completed = false
        dialog?.present(in:window) { completed = true }
        dialog = nil
        XCTAssertNotNil(lifetime,"Removing the source page must not discard unconfirmed recovery words")
        lifetime?.beginConfirmation()
        if let current = lifetime {
            for (entry,index) in zip(current.entries,current.positions) { entry.stringValue = words[index] }
        }
        lifetime?.check()
        XCTAssertTrue(completed)
        XCTAssertNil(lifetime,"The sheet must release its controller after confirmation")
    }
    func testRecoveryBoxRetainsMenloAndLineMetricsWhenClearedAndRefilled() throws {
        let box = RecoveryWordBox(frame:NSRect(x:0,y:0,width:476,height:126))
        let words = words(); box.setWords(words)
        XCTAssertEqual(box.label.font?.pointSize,12.5)
        XCTAssertEqual(box.label.font?.familyName,"Menlo")
        let para = try XCTUnwrap(box.label.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
        XCTAssertEqual(para.minimumLineHeight,25); XCTAssertEqual(para.maximumLineHeight,25)
        XCTAssertEqual(para.alignment,.center); XCTAssertEqual(box.layer?.cornerRadius,9)
        XCTAssertEqual(box.label.stringValue.components(separatedBy:"\n").count,4)
        box.setWords([]); box.setWords(words)
        XCTAssertEqual(SyncKit.splitWords(box.label.stringValue),words)
        try snapshot(box,"component-recovery-box")
    }
}
