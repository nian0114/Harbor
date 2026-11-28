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

    func testRecoveryBoxRetainsMenloAndLineMetricsWhenClearedAndRefilled() throws {
        let box = RecoveryWordBox(frame:NSRect(x:0,y:0,width:476,height:124))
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
