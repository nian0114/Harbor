import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ShareFieldGroupingTests: XCTestCase {
    override func setUp() { _ = NSApplication.shared }
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    private func view(_ id: String, in root: NSView) throws -> NSView {
        try XCTUnwrap(all(root).first { $0.accessibilityIdentifier() == id })
    }
    private func caption(_ text: String, in root: NSView) throws -> NSTextField {
        try XCTUnwrap(all(root).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == text })
    }
    private func bodyChild(_ view: NSView, in modal: HModal) throws -> NSView {
        var child = view
        while let parent = child.superview { if parent === modal.body { return child }; child = parent }
        throw NSError(domain: "ShareFieldGroupingTests", code: 1)
    }
    private func rect(_ view: NSView, in modal: HModal) -> NSRect {
        if let label = view as? NSTextField { return modal.convert(label.alignmentRect(forFrame: label.frame), from: label.superview) }
        return modal.convert(view.bounds, from: view)
    }
    private func gap(_ before: NSView, _ after: NSView, _ value: CGFloat, in modal: HModal, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect(before, in: modal).minY-rect(after, in: modal).maxY, value, accuracy: 0.01, file: file, line: line)
    }

    func testActualHiddenShareControlsHaveBlockFieldsAndIndependentFiveAndThirteenPointGaps() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        let dialog = ShareDialog.present(sess: session, title: "Local", host: "localhost", in: parent), modal = dialog.modal!
        defer { modal.dismiss(false); session.close(); session.free_(); parent.close() }
        let mode = try XCTUnwrap(view("share-mode", in: modal) as? ModalSegmentedControl), modeRow = try view("share-mode-row", in: modal)
        let link = try XCTUnwrap(all(modal).compactMap { $0 as? ShareLinkField }.first)
        let pair = try XCTUnwrap(all(modal).compactMap { $0 as? SharePairingCodeBox }.first)
        let details = try bodyChild(link, in: modal)
        let target = mode.target, action = mode.action, copy = link.copyButton, regeneration = try XCTUnwrap(view("share-regen", in: modal) as? HBtn)
        // Show existing controls for geometry only. Account/share state stays off.
        modeRow.isHidden = false; details.isHidden = false
        link.link = "harbor://share/field-layout-fixture#k=isolated"; pair.codeLabel.setCode("482913")
        for width: CGFloat in [1400, 305, 1400] {
            parent.setContentSize(NSSize(width: width, height: 900)); modal.refitToContent()
            for _ in 0..<8 { modal.layoutSubtreeIfNeeded() }
            let ml = try caption(L("参与权限"), in: modal), ll = try caption(L("共享链接"), in: modal)
            let ph = try XCTUnwrap(regeneration.superview), pt = try view("share-participants-title", in: modal), empty = try view("share-participants-empty", in: modal)
            let surface = (mode.superview as? ModalFieldBox) ?? mode
            gap(ml, surface, 5, in: modal); gap(ll, link, 5, in: modal); gap(ph, pair, 5, in: modal); gap(pt, empty, 5, in: modal)
            gap(pair, ll, 13, in: modal); gap(link, pt, 13, in: modal)
            for (label, input) in [(ml as NSView, surface), (ll, link), (pt, empty)] {
                XCTAssertEqual(rect(label, in: modal).minX, rect(input, in: modal).minX, accuracy: 0.01)
                XCTAssertEqual(rect(label, in: modal).width, rect(input, in: modal).width, accuracy: 0.01)
            }
            XCTAssertTrue(mode.target === target); XCTAssertEqual(mode.action, action)
            XCTAssertTrue(link.copyButton === copy); XCTAssertNotNil(regeneration.onTap)
            XCTAssertEqual(pair.codeLabel.stringValue, "482 913")
            XCTAssertEqual(mode.font?.pointSize, 12.5)
            XCTAssertNil(ShareService.shared.shareForSession(session))
        }
    }

    func testLocalLayoutExposureCannotEnableSharingAndRefreshRestoresTheHiddenDetails() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        let dialog = ShareDialog.present(sess: session, title: "Local", host: "localhost", in: parent), modal = dialog.modal!
        defer { modal.dismiss(false); session.close(); session.free_(); parent.close() }
        let modeRow = try view("share-mode-row", in: modal), mode = try XCTUnwrap(view("share-mode", in: modal) as? ModalSegmentedControl)
        let link = try XCTUnwrap(all(modal).compactMap { $0 as? ShareLinkField }.first), details = try bodyChild(link, in: modal)
        XCTAssertTrue(modeRow.isHidden); XCTAssertTrue(details.isHidden); XCTAssertFalse(mode.isEnabled)
        modeRow.isHidden = false; details.isHidden = false
        NotificationCenter.default.post(name: ShareService.nChanged, object: nil)
        XCTAssertTrue(modeRow.isHidden); XCTAssertTrue(details.isHidden); XCTAssertFalse(mode.isEnabled)
        XCTAssertNil(ShareService.shared.shareForSession(session))
        let done = try XCTUnwrap(view("share-done", in: modal) as? HBtn)
        XCTAssertEqual(done.keyEquivalent, "\r"); done.performClick(nil)
        XCTAssertNil(ShareService.shared.shareForSession(session))
    }
}
