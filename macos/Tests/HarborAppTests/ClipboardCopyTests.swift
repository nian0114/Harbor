import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ClipboardCopyTests: XCTestCase {
    func testCopyExpiryContinuesWhileAnAppKitMenuTracksEvents() {
        let button = CopyButtonFeedback.button(id: "copy-tracking-test")
        let feedback = CopyButtonFeedback(button: button, duration: 1.4,
                                          value: { "public fixture" }, write: { _ in true }, failure: {})
        let port = Port()
        RunLoop.main.add(port, forMode: .eventTracking)
        defer { RunLoop.main.remove(port, forMode: .eventTracking); port.invalidate() }
        XCTAssertTrue(feedback.perform())
        XCTAssertEqual(button.titleText,L("已复制 ✓"))
        // Exercise the actual fingerprint deadline with 40ms of scheduling
        // slack; dispatch coalescing can extend this visible state by ~100ms.
        let deadline = Date(timeIntervalSinceNow: 1.44)
        while button.titleText != L("复制") && Date() < deadline {
            RunLoop.main.run(mode: .eventTracking, before: min(deadline,Date(timeIntervalSinceNow: 0.005)))
        }
        XCTAssertEqual(button.titleText,L("复制"),"Tracking a menu must not hold expired copy feedback")
    }
    func testCaptureBoardReceivesRealDefaultCopyAndExplicitBoardKeepsPrecedence() throws {
        let explicit = NSPasteboard(name: .init("HarborExplicitCopyTest-" + UUID().uuidString))
        defer { ClipboardCopy.endDevCapture(); explicit.releaseGlobally() }
        explicit.setString("previous explicit value", forType: .string)
        ClipboardCopy.beginDevCapture()
        let capture = try XCTUnwrap(ClipboardCopy.devCapturePasteboard)
        XCTAssertNotEqual(capture.name, explicit.name)
        XCTAssertTrue(ClipboardCopy.write("public fingerprint fixture"))
        XCTAssertEqual(capture.string(forType: .string), "public fingerprint fixture")
        XCTAssertEqual(explicit.string(forType: .string), "previous explicit value")
        XCTAssertTrue(ClipboardCopy.write("explicit destination", to: explicit))
        XCTAssertEqual(explicit.string(forType: .string), "explicit destination")
        XCTAssertEqual(capture.string(forType: .string), "public fingerprint fixture")
        XCTAssertFalse(ClipboardCopy.write(""))
        XCTAssertEqual(capture.string(forType: .string), "public fingerprint fixture")
    }
    func testCaptureCopyUsesTheRealButtonWriterAndNewFixtureClearsOldState() throws {
        defer { ClipboardCopy.endDevCapture() }
        ClipboardCopy.beginDevCapture()
        let first = try XCTUnwrap(ClipboardCopy.devCapturePasteboard)
        let button = CopyButtonFeedback.button(id: "capture-copy-test")
        var expiry: (() -> Void)?
        _ = CopyButtonFeedback(button: button, duration: 1.4, value: { "SHA256:public-fixture" },
                              schedule: { _, action in expiry = action },
                              failure: { XCTFail("Real private pasteboard write failed") })
        button.performClick(nil)
        XCTAssertEqual(first.string(forType: .string), "SHA256:public-fixture")
        XCTAssertEqual(button.titleText, L("已复制 ✓"))
        expiry?(); XCTAssertEqual(button.titleText, L("复制"))
        ClipboardCopy.beginDevCapture()
        let second = try XCTUnwrap(ClipboardCopy.devCapturePasteboard)
        XCTAssertNotEqual(second.name, first.name)
        XCTAssertNil(second.string(forType: .string))
        ClipboardCopy.endDevCapture()
        XCTAssertNil(ClipboardCopy.devCapturePasteboard)
    }
    private final class FixtureSurface: NSView {
        override func draw(_ dirtyRect: NSRect) { Theme.dyn("content").setFill(); bounds.fill() }
    }
    func testShareComponentShowsRealCopyResetAndInjectedFailureInANativeWindow() throws {
        let board = NSPasteboard(name: .init("HarborCopyComponent-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        var acceptsWrite = true
        let field = ShareLinkField(write: { acceptsWrite && ClipboardCopy.write($0, to: board) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { OperationFeedback.dismissAll(in: window); window.close() }
        window.contentView = FixtureSurface(frame: NSRect(x: 0, y: 0, width: 520, height: 300))
        let caption = NSTextField(labelWithString: "Isolated share-link component; no live share service")
        caption.frame = NSRect(x: 22, y: 260, width: 476, height: 20)
        window.contentView!.addSubview(caption)
        window.contentView!.addSubview(field)
        field.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 22),
            field.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: 40),
            field.widthAnchor.constraint(equalToConstant: 476),
        ])
        field.link = "harbor://share/clipboard-fixture?s=http://127.0.0.1#disposable-component-only"
        func snapshot(_ name: String) throws {
            window.contentView!.layoutSubtreeIfNeeded()
            guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let view = window.contentView!
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        try snapshot("copy-share-initial")
        field.copyButton.performClick(nil)
        XCTAssertEqual(board.string(forType: .string), field.link)
        XCTAssertEqual(field.copyButton.titleText, L("已复制 ✓"))
        try snapshot("copy-share-copied")
        let until = Date(timeIntervalSinceNow: 2.5)
        while field.copyButton.titleText != L("复制") && Date() < until {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertEqual(field.copyButton.titleText, L("复制"))
        try snapshot("copy-share-reset")
        acceptsWrite = false; field.copyButton.performClick(nil)
        XCTAssertEqual(field.copyButton.titleText, L("复制"))
        try snapshot("copy-share-write-rejected")
    }
    func testNamedPasteboardReceivesExactUnicodeAndEmptyCopyKeepsItsPreviousValue() {
        let board = NSPasteboard(name: .init("HarborCopyTest-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let text = "ssh-ed25519 PUBLIC_FIXTURE\nUnicode: \u{1f680}"
        XCTAssertTrue(ClipboardCopy.write(text, to: board))
        XCTAssertEqual(board.string(forType: .string), text)
        XCTAssertFalse(ClipboardCopy.write("", to: board))
        XCTAssertEqual(board.string(forType: .string), text)
    }
    func testRepeatedClicksRestartTheCorrectDeadlineAndFailureNeverLooksSuccessful() {
        for duration in [1.4, 1.5] {
            let button = CopyButtonFeedback.button(id: "copy-test")
            var callbacks: [() -> Void] = [], delays: [TimeInterval] = [], failures = 0
            var acceptsWrite = true, written: [String] = []
            let feedback = CopyButtonFeedback(button: button, duration: duration, value: { "fixture" }, write: {
                written.append($0); return acceptsWrite
            }, schedule: { delays.append($0); callbacks.append($1) }, failure: { failures += 1 })
            XCTAssertTrue(feedback.perform()); XCTAssertTrue(feedback.perform())
            XCTAssertEqual(button.titleText, L("已复制 ✓")); XCTAssertEqual(delays, [duration, duration])
            callbacks[0](); XCTAssertEqual(button.titleText, L("已复制 ✓"))
            callbacks[1](); XCTAssertEqual(button.titleText, L("复制"))
            XCTAssertTrue(feedback.perform()); acceptsWrite = false
            XCTAssertFalse(feedback.perform()); XCTAssertEqual(button.titleText, L("复制"))
            callbacks[2](); XCTAssertEqual(button.titleText, L("复制")); XCTAssertEqual(failures, 1)
            XCTAssertEqual(written.count, 4)
        }
    }
    func testMissingValueDoesNotWriteAndReleasedButtonDoesNotRetainTheController() {
        weak var weakFeedback: CopyButtonFeedback?
        autoreleasepool {
            let button = CopyButtonFeedback.button(id: "copy-test")
            var value: String?, writes = 0
            let feedback = CopyButtonFeedback(button: button, duration: 1.4, value: { value }, write: { _ in
                writes += 1; return true
            }, failure: {})
            XCTAssertFalse(feedback.perform()); XCTAssertEqual(button.titleText, L("复制"))
            XCTAssertEqual(writes, 0)
            value = "fixture"; XCTAssertTrue(feedback.perform()); XCTAssertEqual(writes, 1)
            weakFeedback = feedback
        }
        XCTAssertNil(weakFeedback)
    }
    func testShareLinkCopiesTheLatestSourceAndResetsWhenTheLinkChanges() {
        let board = NSPasteboard(name: .init("HarborShareCopyTest-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        var live: String? = "harbor://share/first#fixture"
        let field = ShareLinkField(value: { live }, write: { ClipboardCopy.write($0, to: board) })
        field.link = live; live = "harbor://share/current#fixture"
        field.copyButton.performClick(nil)
        XCTAssertEqual(board.string(forType: .string), live)
        XCTAssertEqual(field.copyButton.titleText, L("已复制 ✓"))
        field.link = live; XCTAssertEqual(field.copyButton.titleText, L("复制"))
        live = nil; field.link = nil
        XCTAssertFalse(field.copyButton.isEnabled); XCTAssertTrue(field.label.stringValue.isEmpty)
        XCTAssertTrue(field.label.isSelectable)
    }
    func testCopyButtonReservesBothLabelsWithoutChangingItsWidth() throws {
        let button = CopyButtonFeedback.button(id: "copy-test")
        let width = try XCTUnwrap(button.constraints.first { $0.firstAttribute == .width }).constant
        let copied = ceil((L("已复制 ✓") as NSString).size(withAttributes: [.font: button.contentFont]).width)
        XCTAssertGreaterThanOrEqual(width, copied + 20)
        _ = CopyButtonFeedback(button: button, duration: 1.4, value: { "fixture" }, write: { _ in true }, schedule: { _, _ in }, failure: {})
        button.performClick(nil)
        XCTAssertEqual(button.constraints.first { $0.firstAttribute == .width }?.constant, width)
    }
    func testPublicKeyMissingAndRejectedWriteGiveVisibleErrorsInsteadOfSuccess() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { OperationFeedback.dismissAll(in: window); window.close() }
        let page = KeychainPage(frame: window.contentView!.bounds); window.contentView!.addSubview(page)
        let object = try XCTUnwrap(hb_obj_new("key")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "name", "copy fixture")
        hb_obj_set_str(object, "public", "ssh-ed25519 PUBLIC_FIELD_ONLY fixture")
        hb_obj_set_str(object, "private", "PRIVATE_MUST_NOT_BE_COPIED")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        var attempted = ""
        page.copyPub(id: id, write: { attempted = $0; return false })
        XCTAssertEqual(attempted, "ssh-ed25519 PUBLIC_FIELD_ONLY fixture")
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        var labels = views(window.contentView!).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(labels.contains(ClipboardCopy.failureMessage)); XCTAssertFalse(labels.contains(L("公钥已复制")))
        OperationFeedback.dismissAll(in: window)
        page.copyPub(id: "missing-fixture", write: { _ in XCTFail("Missing key copied"); return true })
        labels = views(window.contentView!).compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertTrue(labels.contains(L("公钥不可用，请先导入或生成密钥")))
    }
}
