import AppKit
import QuartzCore
import XCTest
@testable import Harbor

final class ModalEntranceTests: XCTestCase {
    private final class EntryView: NSView {
        var opacityAtDisplay: [Float] = []
        override func displayIfNeeded() {
            opacityAtDisplay.append(layer?.opacity ?? 1)
            super.displayIfNeeded()
        }
    }
    private final class EntryWindow: ModalWindow {
        var opacityAtOrdering: [Float] = []
        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
            if place != .out { opacityAtOrdering.append(contentView?.layer?.opacity ?? 1) }
            super.order(place, relativeTo: otherWin)
        }
    }
    private func parent() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:800),
                              styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        return window
    }
    private func sheet(_ content:NSView) -> ModalWindow {
        let window = EntryWindow(contentRect:NSRect(x:0,y:0,width:520,height:200),
                                 styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = content
        return window
    }
    func testSheetDisplaysCompleteContentWithoutASeparateEntrance() throws {
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = previous }
        let parent = self.parent(), content = EntryView(frame:NSRect(x:0,y:0,width:520,height:200))
        content.wantsLayer = true
        let input = NSTextField(frame:NSRect(x:20,y:20,width:220,height:28))
        input.stringValue = "Keep the draft"; content.addSubview(input)
        let window = sheet(content)
        defer { parent.endSheet(window); ViewEntrance.cancel(in:content); window.close(); parent.close() }
        window.initialFirstResponder = input
        window.fitToParent(parent) { _ in 360 }
        window.present(in:parent)
        let layer = try XCTUnwrap(content.layer)
        XCTAssertEqual(window.animationBehavior, .none)
        XCTAssertTrue(window.sheetParent === parent)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(content.opacityAtDisplay.allSatisfy { $0 == 1 })
        XCTAssertFalse(content.opacityAtDisplay.isEmpty)
        XCTAssertTrue((window as? EntryWindow)?.opacityAtOrdering.allSatisfy { $0 == 1 } == true)
        XCTAssertEqual(layer.bounds.size, NSSize(width:ModalLayout.width,height:360))
        XCTAssertNil(layer.animation(forKey:"harbor-modal-entry"))
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location:2,length:4))
        // Refitting, focusing and a duplicate presentation request must keep
        // this same window/content and must not introduce an entrance.
        window.present(in:parent)
        for width:CGFloat in [450,1100] {
            parent.setContentSize(NSSize(width:width,height:800))
            window.refit(); content.layoutSubtreeIfNeeded()
        }
        XCTAssertNil(layer.animation(forKey:"harbor-modal-entry"))
        XCTAssertTrue(window.contentView === content)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), NSRange(location:2,length:4))
        XCTAssertEqual(input.stringValue, "Keep the draft")
    }
    func testGenericModalAndHostFormUseTheSameSinglePresentation() throws {
        let parent = self.parent()
        defer { parent.close() }
        let modal = HModal(title:"Settings fixture")
        let input = NSTextField(string:"Retain this value")
        input.heightAnchor.constraint(equalToConstant:28).isActive = true
        modal.addBody(input); modal.addFootBtn("Cancel",accept:false)
        var replies:[Bool] = []
        modal.present(kind:"modal-entry-test",in:parent) { replies.append($0) }
        let window = try XCTUnwrap(modal.window)
        XCTAssertEqual(window.animationBehavior, .none)
        XCTAssertTrue(window.sheetParent === parent)
        XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === input)
        XCTAssertNil(modal.layer?.animation(forKey:"harbor-modal-entry"))
        XCTAssertEqual(modal.layer?.opacity, 1)
        modal.dismiss(false)
        XCTAssertNil(modal.layer?.animation(forKey:"harbor-modal-entry"))
        XCTAssertEqual(replies, [false])
        let deadline = Date(timeIntervalSinceNow:1)
        while parent.attachedSheet != nil && Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        let hostWindow = HostEditorWindow(contentRect:NSRect(x:0,y:0,width:520,height:640),
                                          styleMask:.borderless,backing:.buffered,defer:false)
        hostWindow.isReleasedWhenClosed = false; hostWindow.alphaValue = 0
        let form = HostForm(frame:hostWindow.contentView!.bounds)
        hostWindow.contentView = form; hostWindow.initialFirstResponder = form.initialField
        hostWindow.fitToParent(parent) { _ in 640 }
        defer { parent.endSheet(hostWindow); ViewEntrance.cancel(in:form); hostWindow.close() }
        hostWindow.present(in:parent)
        XCTAssertEqual(hostWindow.animationBehavior, .none)
        XCTAssertTrue((hostWindow.firstResponder as? NSTextView)?.delegate === form.initialField, "Responder \(String(describing: hostWindow.firstResponder)); editor \(String(describing: form.initialField.currentEditor()))")
        XCTAssertNil(form.layer?.animation(forKey:"harbor-modal-entry"))
        XCTAssertEqual(form.layer?.opacity, 1)
    }
    func testStandaloneWindowIsOpaqueBeforeItIsOrdered() throws {
        _ = NSApplication.shared
        let content = EntryView(frame: NSRect(x: 0, y: 0, width: 520, height: 240))
        content.wantsLayer = true; content.layer?.opacity = 0
        let window = try XCTUnwrap(sheet(content) as? EntryWindow)
        defer { window.close() }
        window.present(in: nil)
        XCTAssertFalse(window.opacityAtOrdering.isEmpty)
        XCTAssertTrue(window.opacityAtOrdering.allSatisfy { $0 == 1 })
        XCTAssertTrue(content.opacityAtDisplay.allSatisfy { $0 == 1 })
        XCTAssertNil(content.layer?.animation(forKey: "harbor-modal-entry"))
    }
    func testReducedMotionSkipsBothNativeAndContentEntrance() throws {
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = previous }
        let parent = self.parent(), content = EntryView(frame:NSRect(x:0,y:0,width:520,height:240))
        content.wantsLayer = true
        let window = sheet(content)
        defer { parent.endSheet(window); window.close(); parent.close() }
        window.present(in:parent)
        XCTAssertEqual(window.animationBehavior, .none)
        XCTAssertTrue(window.sheetParent === parent)
        XCTAssertTrue(window.isVisible)
        let layer = try XCTUnwrap(content.layer)
        XCTAssertNil(layer.animation(forKey:"harbor-modal-entry"))
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
    }
}
