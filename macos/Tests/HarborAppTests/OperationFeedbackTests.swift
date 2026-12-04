import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class OperationFeedbackTests: XCTestCase {
    private var now: TimeInterval = 100
    private var window: NSWindow!
    private var source: NSView!
    override func setUp() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        source = NSView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(source)
        now = 100
    }
    override func tearDown() {
        OperationFeedback.dismissAll(in: window)
        window.close(); source = nil; window = nil
    }
    func testVisibleFeedbackKeepsItsDeadlineFocusAndActionWhileAllSkinsRefreshItsActualColors() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        source.addSubview(field); window.makeFirstResponder(field)
        let focus = window.firstResponder
        for kind in [ToastKind.info, .ok, .err] {
            now = 100; var actions = 0, dismissals = 0
            let toast = SftpToast(text: "First line\nSecond line", title: "Fixture", kind: kind,
                action: "Undo", onAction: { actions += 1 }, onDismiss: { dismissals += 1 }, clock: { self.now })
            OperationFeedback.show(toast, from: source); window.contentView!.layoutSubtreeIfNeeded()
            func view(_ id: String) throws -> NSView { try XCTUnwrap(toast.subviews.first { $0.accessibilityIdentifier() == id }) }
            func label(_ id: String) throws -> NSTextField { try XCTUnwrap(try view(id) as? NSTextField) }
            let surface = try view("toast-surface"), icon = try view("toast-icon")
            let backdrop = try XCTUnwrap(try view("toast-backdrop") as? NSVisualEffectView)
            let frame = toast.frame
            now = 104
            for skin in AppTheme.all {
                Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
                XCTAssertEqual(surface.layer?.backgroundColor, skin.color("card").color.withAlphaComponent(0.96).cgColor)
                XCTAssertEqual(surface.layer?.borderWidth, 1)
                XCTAssertEqual(surface.layer?.borderColor, skin.color("overlay-border").color.cgColor)
                XCTAssertEqual(backdrop.layer?.borderWidth, 0)
                XCTAssertEqual(backdrop.appearance?.name, skin.isDark ? .darkAqua : .aqua)
                XCTAssertEqual(icon.layer?.backgroundColor, skin.color(kind == .ok ? "green" : kind == .err ? "red" : "blue").color.cgColor)
                for (id, role) in [("toast-title", "text"), ("toast-body", "text-2"), ("toast-source", "text-3")] {
                    XCTAssertEqual(try label(id).textColor, skin.color(role).color)
                }
                let body = try label("toast-body").attributedStringValue
                XCTAssertEqual(body.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, skin.color("text-2").color)
                let paragraph = try XCTUnwrap(body.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
                XCTAssertEqual(paragraph.minimumLineHeight, 16.8); XCTAssertEqual(paragraph.maximumLineHeight, 16.8)
                XCTAssertEqual(toast.devState["age"] as? Double, 4)
                XCTAssertEqual(toast.phase, .visible); XCTAssertTrue(toast.actionButton!.isEnabled)
                XCTAssertTrue(window.firstResponder === focus); XCTAssertEqual(toast.frame, frame)
                XCTAssertEqual(actions, 0); XCTAssertEqual(dismissals, 0)
            }
            toast.actionButton?.performClick(nil); toast.actionButton?.performClick(nil)
            XCTAssertEqual(actions, 1); XCTAssertEqual(dismissals, 1)
            XCTAssertEqual(toast.phase, .removed)
        }
    }
    func testCardsStackWrapAndKeepTheOriginalInputFocus() throws {
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        source.addSubview(field); window.makeFirstResponder(field)
        let focus = window.firstResponder
        let first = SftpToast(text: String(repeating: "Long content ", count: 25))
        let second = SftpToast(text: "Another result")
        OperationFeedback.show(first, from: source); OperationFeedback.show(second, from: source)
        window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.firstResponder === focus)
        let root = window.contentView!.bounds
        let one = first.convert(first.bounds, to: window.contentView!)
        let two = second.convert(second.bounds, to: window.contentView!)
        XCTAssertEqual(one.width, 340, accuracy: 0.1)
        XCTAssertEqual(root.maxX - one.maxX, 14, accuracy: 0.1)
        XCTAssertEqual(root.maxY - one.maxY, 60, accuracy: 0.1)
        XCTAssertEqual(one.minY - two.maxY, 10, accuracy: 0.1)
        XCTAssertGreaterThan(one.height, two.height)
        let body = try XCTUnwrap(first.subviews.first { $0.accessibilityIdentifier() == "toast-body" })
        XCTAssertLessThanOrEqual(body.frame.maxY, first.bounds.maxY - 12)
        XCTAssertNil(first.superview?.hitTest(NSPoint(x: 10, y: 200)))
    }
    func testUndoExecutesOnceEvenWithReentrantClicksAndDismissal() {
        var actions = 0, dismissals = 0
        var toast: SftpToast!
        toast = SftpToast(text: "Deleted", action: "Undo", onAction: {
            actions += 1
            toast.actionButton?.performClick(nil)
            toast.dismiss()
        }, onDismiss: { dismissals += 1 }, clock: { self.now })
        OperationFeedback.show(toast, from: source)
        toast.actionButton?.performClick(nil)
        toast.actionButton?.performClick(nil)
        toast.dismiss()
        XCTAssertEqual(actions, 1); XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(toast.phase, .removed); XCTAssertNil(toast.superview)
    }
    func testExpirationDisablesUndoBeforeAnimationAndRemovesAfter350ms() {
        var actions = 0, dismissals = 0
        let toast = SftpToast(text: "Deleted", action: "Undo", onAction: { actions += 1 },
                             onDismiss: { dismissals += 1 }, clock: { self.now })
        OperationFeedback.show(toast, from: source)
        now += 9; toast.tick()
        XCTAssertEqual(toast.phase, .exiting)
        XCTAssertEqual(dismissals, 1); XCTAssertFalse(toast.actionButton!.isEnabled)
        XCTAssertNotNil(toast.superview)
        toast.actionButton?.performClick(nil)
        XCTAssertEqual(actions, 0)
        now += 0.34; toast.tick(); XCTAssertNotNil(toast.superview)
        now += 0.02; toast.tick(); XCTAssertNil(toast.superview)
        XCTAssertEqual(dismissals, 1)
    }
    func testPlainInformationExpiresAtSixSeconds() {
        let toast = SftpToast(text: "Information", clock: { self.now })
        OperationFeedback.show(toast, from: source)
        now = 105.99; toast.tick(); XCTAssertEqual(toast.phase, .visible)
        now = 106; toast.tick(); XCTAssertEqual(toast.phase, .exiting)
    }
    func testSourceCleanupDoesNotDismissAnotherSourcesActionAndCloseFinalizesItOnce() {
        let other = NSView(); window.contentView!.addSubview(other)
        var first = 0, second = 0
        let one = SftpToast(text: "one", onDismiss: { first += 1 })
        let two = SftpToast(text: "two", onDismiss: { second += 1 })
        OperationFeedback.show(one, from: source); OperationFeedback.show(two, from: other)
        OperationFeedback.dismiss(from: source)
        XCTAssertEqual(first, 1); XCTAssertEqual(second, 0)
        XCTAssertNotNil(two.superview)
        window.close()
        XCTAssertEqual(second, 1)
        OperationFeedback.dismissAll(in: window)
        XCTAssertEqual(second, 1)
    }
    func testSheetDismissalImmediatelyRemovesItsCardsAndKeepsParentFeedback() throws {
        window.alphaValue=0;window.orderBack(nil)
        for accepted in [false,true] {
            let modal=HModal(title:"Fixture")
            var completions=0,dismissals=0,actions=0
            modal.present(kind:"feedback-fixture",in:window) { _ in completions += 1 }
            let sheet=try XCTUnwrap(window.attachedSheet);sheet.alphaValue=0
            let parentCard=SftpToast(text:"Parent information",clock:{self.now})
            let card=SftpToast(text:"Sheet information",action:"Undo",onAction:{actions += 1},
                onDismiss:{ dismissals += 1;modal.dismiss(false) },clock:{self.now})
            OperationFeedback.show(parentCard,from:source);OperationFeedback.show(card,from:modal)
            XCTAssertTrue(card.window === sheet);XCTAssertTrue(parentCard.window === window)
            modal.dismiss(accepted)
            XCTAssertEqual(card.phase,.removed)
            XCTAssertNil(card.superview)
            XCTAssertEqual(dismissals,1)
            XCTAssertEqual(completions,1)
            card.actionButton?.performClick(nil)
            XCTAssertEqual(actions,0,"A retained callback from a closed sheet must not execute")
            XCTAssertEqual(parentCard.phase,.visible);XCTAssertNotNil(parentCard.superview)
            parentCard.dismiss()
            let deadline=Date(timeIntervalSinceNow:2)
            while sheet.sheetParent != nil && Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
            XCTAssertNil(sheet.sheetParent)
        }
    }
    func testPreventedSheetDismissalRetainsItsFeedbackUntilDismissalIsAllowed() throws {
        window.alphaValue=0;window.orderBack(nil)
        let modal=HModal(title:"Fixture");modal.permitsDismissal={ $0 }
        modal.present(kind:"feedback-fixture",in:window) { _ in }
        let sheet=try XCTUnwrap(window.attachedSheet);sheet.alphaValue=0
        var dismissals=0
        let card=SftpToast(text:"Sheet information",onDismiss:{dismissals += 1},clock:{self.now})
        OperationFeedback.show(card,from:modal)
        modal.dismiss(false)
        XCTAssertEqual(card.phase,.visible);XCTAssertNotNil(card.superview)
        XCTAssertTrue(sheet.sheetParent === window);XCTAssertEqual(dismissals,0)
        modal.dismiss(true)
        XCTAssertEqual(card.phase,.removed);XCTAssertNil(card.superview);XCTAssertEqual(dismissals,1)
    }
    func testExportReportsOnlyTheActualFileWriteResult() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-export-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("public.txt")
        XCTAssertTrue(OperationFeedback.write("public fixture", to: destination, success: "exported", in: source))
        XCTAssertEqual(try String(contentsOf: destination), "public fixture")
        OperationFeedback.dismissAll(in: window)
        XCTAssertFalse(OperationFeedback.write("must fail", to: directory.appendingPathComponent("absent/file.txt"),
                                               success: "exported", in: source))
        let cards = window.contentView!.subviews.flatMap(\.subviews).compactMap { $0 as? SftpToast }
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.first?.kind, .err)
        XCTAssertTrue(cards.first?.accessibilityLabel()?.contains("file.txt") == true)
        XCTAssertFalse(cards.first?.accessibilityLabel()?.contains("exported") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("absent/file.txt").path))
    }
}
