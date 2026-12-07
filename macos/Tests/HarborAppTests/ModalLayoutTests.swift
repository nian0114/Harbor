import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func settle(_ v: NSView) { for _ in 0..<5 { v.layoutSubtreeIfNeeded() } }
    func testHeaderBodyAndFooterUseTheirEffectivePadding() throws {
        let modal = HModal(title: "Fixture")
        let first = NSView(), last = NSView()
        first.heightAnchor.constraint(equalToConstant: 30).isActive = true
        last.heightAnchor.constraint(equalToConstant: 40).isActive = true
        modal.addBody(first); modal.addBody(last)
        modal.addFootBtn("Cancel", accept: false)
        modal.addFootBtn("Save", accept: true)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 500))
        modal.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(modal)
        NSLayoutConstraint.activate([modal.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            modal.topAnchor.constraint(equalTo: root.topAnchor), modal.widthAnchor.constraint(equalToConstant: 520),
            modal.heightAnchor.constraint(equalToConstant: 300)])
        settle(root)
        XCTAssertEqual(modal.bounds.maxY-modal.headRow.frame.maxY, 17, accuracy: 0.5)
        XCTAssertEqual(modal.bounds.maxX-modal.headRow.frame.maxX, 23, accuracy: 0.5)
        XCTAssertEqual(modal.body.edgeInsets.top, 16)
        XCTAssertEqual(modal.body.edgeInsets.bottom, 16)
        XCTAssertEqual(last.frame.minY-first.frame.maxY, 13, accuracy: 0.5)
        XCTAssertEqual(modal.foot.frame.minY, 17, accuracy: 0.5)
        XCTAssertEqual(modal.foot.spacing, 9)
    }
    func testCloseButtonUsesThirteenPointArtAndRealThemeAwareHover() throws {
        let modal = HModal(title: "Fixture")
        let close = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "modal-close" })
        XCTAssertEqual(close.image?.size, NSSize(width: 13, height: 13))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        close.mouseEntered(with: event)
        XCTAssertTrue(close.layer?.animationKeys()?.isEmpty ?? true)
        for mode: Theme.Mode in [.light, .dark] {
            Theme.mode = mode; Theme.reapply()
            XCTAssertEqual(close.layer?.backgroundColor, Theme.btn.color.cgColor)
            XCTAssertEqual(close.layer?.cornerRadius, 6)
        }
        close.mouseExited(with: event)
        XCTAssertNil(close.layer?.backgroundColor)
    }
    func testLongTitleCannotWidenTheModalOrDisplaceItsActions() throws {
        let title = "远程桌面显示与转发 · " + String(repeating: "Long remote host 上海可用区 ", count: 12)
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let modal = HModal(title: title, icon: "sliders")
        let body = NSView()
        body.heightAnchor.constraint(equalToConstant: 300).isActive = true
        modal.addBody(body)
        let done = modal.addFootBtn("Done", accept: true)
        modal.present(kind: "long-title-layout-test", in: parent) { _ in }
        let sheet = try XCTUnwrap(modal.window)
        defer { modal.dismiss(false); parent.close() }
        let label = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "modal-title" })
        let close = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "modal-close" })
        for size in [NSSize(width: 1400, height: 900), NSSize(width: 640, height: 420),
                     NSSize(width: 1400, height: 900)] {
            parent.setContentSize(size)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)); settle(modal)
            XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.5)
            XCTAssertLessThanOrEqual(sheet.frame.height, floor(size.height * 0.86) + 0.5)
            let closeFrame = modal.convert(close.bounds, from: close)
            let labelFrame = modal.convert(label.bounds, from: label)
            XCTAssertEqual(closeFrame.width, 29, accuracy: 0.5)
            XCTAssertEqual(modal.bounds.maxX - closeFrame.maxX, 23, accuracy: 0.5)
            XCTAssertLessThanOrEqual(labelFrame.maxX, closeFrame.minX - 8)
            XCTAssertLessThanOrEqual(labelFrame.width, 430)
            XCTAssertTrue(modal.bounds.contains(modal.convert(done.bounds, from: done)))
            XCTAssertEqual(label.stringValue, title)
            XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
        }
    }
    func testTallModalFitsItsParentAndKeepsActionsOutsideTheScrollableBody() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 480),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let modal = HModal(title: "Tall fixture")
        for _ in 0..<15 {
            let input = NSTextField(string: "Preserve typed value")
            input.heightAnchor.constraint(equalToConstant: 36).isActive = true
            modal.addBody(input)
        }
        var replies: [Bool] = []
        modal.addFootBtn("Cancel", accept: false)
        modal.addFootBtn("Save", accept: true)
        modal.present(kind: "layout-test", in: parent) { replies.append($0) }
        // A hidden test parent need not display a sheet, but the real content
        // window still goes through the same width/height fitting path.
        let sheet = try XCTUnwrap(modal.window)
        defer { modal.dismiss(false); parent.close() }
        settle(modal)
        XCTAssertLessThanOrEqual(sheet.frame.width, 500*0.92+0.5)
        XCTAssertLessThanOrEqual(sheet.frame.height, 480*0.86+0.5)
        let scroll = try XCTUnwrap(modal.body.enclosingScrollView)
        XCTAssertGreaterThan(modal.body.bounds.height, scroll.contentSize.height)
        XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        let inputs = descendants(modal.body).compactMap { $0 as? NSTextField }
        XCTAssertEqual(inputs.count, 15)
        sheet.makeFirstResponder(inputs[0])
        parent.setContentSize(NSSize(width: 640, height: 900))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)); settle(modal)
        XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.5)
        XCTAssertLessThanOrEqual(sheet.frame.height, 900*0.86+0.5)
        XCTAssertEqual(inputs[0].stringValue, "Preserve typed value")
        modal.dismiss(false); modal.dismiss(true)
        XCTAssertEqual(replies, [false])
    }
    func testHostEditorUsesTheSharedViewportAndRetainsTextWhileResizing() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; defer { parent.close() }
        let sheet = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false; defer { sheet.close() }
        let form = HostForm(frame: sheet.contentView!.bounds)
        sheet.contentView = form
        form.initialField.stringValue = "Keep this host name"
        sheet.makeFirstResponder(form.initialField)
        sheet.fitToParent(parent) { _ in 640 }
        for height: CGFloat in [480, 900, 480] {
            parent.setContentSize(NSSize(width: 640, height: height)); settle(form)
            XCTAssertLessThanOrEqual(sheet.frame.height, height*0.86+0.5)
            let scroll = try XCTUnwrap(descendants(form).compactMap { $0 as? NSScrollView }.first)
            let save = try XCTUnwrap(descendants(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
            let close = try XCTUnwrap(descendants(form).compactMap { $0 as? ModalCloseButton }.first)
            XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0, scroll.contentSize.height)
            XCTAssertTrue(form.bounds.contains(form.convert(save.bounds, from: save)))
            XCTAssertEqual(form.bounds.maxY-form.convert(close.bounds, from: close).maxY, 17, accuracy: 0.5)
            XCTAssertEqual(form.initialField.stringValue, "Keep this host name")
            let address = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first {
                $0.accessibilityIdentifier() == "hf-address" })
            let firstBox = try XCTUnwrap(form.initialField.superview)
            let nextBox = try XCTUnwrap(address.superview)
            XCTAssertTrue(firstBox.superview === nextBox.superview)
            XCTAssertEqual(nextBox.frame.minY-firstBox.frame.maxY, 13+24, accuracy: 0.5)
        }
    }
    func testForwardFormMovesExistingActionsOutsideTheScrollableBody() throws {
        let modal = HModal(title: "New forwarding")
        let form = ForwardForm(frame: .zero)
        form.install(in: modal)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        root.addSubview(modal); modal.frame = root.bounds; settle(root)
        let cancel = try XCTUnwrap(descendants(modal.foot).compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "fwdf-cancel" })
        let start = try XCTUnwrap(descendants(modal.foot).compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "fwdf-savestart" })
        XCTAssertTrue(cancel.target === form); XCTAssertTrue(start.target === form)
        XCTAssertEqual(start.keyEquivalent, "\r")
        XCTAssertFalse(descendants(modal.body).contains { $0 === cancel || $0 === start })
        let scroll = try XCTUnwrap(form.enclosingScrollView)
        XCTAssertGreaterThan(modal.body.bounds.height, scroll.contentSize.height)
        XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        var cancelled = false
        form.onDone = { start, object in
            XCTAssertFalse(start); XCTAssertNil(object); cancelled = true
        }
        cancel.performClick(nil)
        XCTAssertTrue(cancelled)
    }
}
