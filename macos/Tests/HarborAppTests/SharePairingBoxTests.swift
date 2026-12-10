import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SharePairingBoxTests: XCTestCase {
    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    func testProductionPairingBoxKeepsExplanationInsideAndRegenerationOutside() throws {
        _ = NSApplication.shared
        let choice = Lang.appliedChoice, languageCode = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN")
        defer { Lang.apply(choice.rawValue,preferredLanguages:[languageCode],enTable:table) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        let dialog = ShareDialog.present(sess: session, title: "Local", host: "localhost", in: window)
        defer { dialog.modal.dismiss(false); session.close(); session.free_(); window.close() }
        let all = views(dialog.modal)
        let code = try XCTUnwrap(all.compactMap { $0 as? SharePairingCodeLabel }.first)
        let box = try XCTUnwrap(code.superview)
        let detail = try XCTUnwrap(all.compactMap { $0 as? NSTextField }.first {
            $0.stringValue == L("E2EE 密钥经配对码 PAKE 交换")
        })
        let regeneration = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "share-regen" } as? HBtn)
        XCTAssertTrue(detail.superview === box)
        XCTAssertFalse(regeneration.isDescendant(of: box))
        XCTAssertNotNil(regeneration.onTap)
        code.setCode("482913")
        XCTAssertEqual(code.stringValue, "482 913"); XCTAssertTrue(code.isSelectable)
        XCTAssertEqual(code.font?.fontName, "Menlo-Regular")
        let parent = try XCTUnwrap(box.superview as? NSStackView)
        NSLayoutConstraint.deactivate(parent.constraints.filter { ($0.firstItem as? NSView) === box || ($0.secondItem as? NSView) === box })
        parent.removeArrangedSubview(box); box.removeFromSuperview()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 900))
        root.addSubview(box); box.translatesAutoresizingMaskIntoConstraints = false
        let width = box.widthAnchor.constraint(equalToConstant: 476)
        NSLayoutConstraint.activate([width, box.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                     box.topAnchor.constraint(equalTo: root.topAnchor)])
        var headerWidth: NSLayoutConstraint?
        if !regeneration.isDescendant(of: box), let header = regeneration.superview as? NSStackView,
           let headerParent = header.superview as? NSStackView {
            NSLayoutConstraint.deactivate(headerParent.constraints.filter {
                ($0.firstItem as? NSView) === header || ($0.secondItem as? NSView) === header
            })
            headerParent.removeArrangedSubview(header); header.removeFromSuperview()
            header.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(header)
            headerWidth = header.widthAnchor.constraint(equalToConstant: 476)
            NSLayoutConstraint.activate([headerWidth!, header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                         header.topAnchor.constraint(equalTo: root.topAnchor, constant: -120)])
        }
        for size: CGFloat in [476, 280, 476] {
            width.constant = size; headerWidth?.constant = size
            for _ in 0..<8 { root.layoutSubtreeIfNeeded() }
            XCTAssertEqual(box.bounds.height, size == 476 ? 42 : 62, accuracy: 0.01)
            XCTAssertEqual(code.alignmentRect(forFrame: code.frame).minX, 14, accuracy: 0.01)
            XCTAssertEqual(code.alignmentRect(forFrame: code.frame).width,
                           size == 476 ? 106.65625 : 97.28125, accuracy: 0.5)
            if detail.superview === box {
                let rect = detail.alignmentRect(forFrame: detail.frame)
                XCTAssertEqual(size-rect.maxX, 14, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(rect.minX-code.alignmentRect(forFrame: code.frame).maxX, 7.99)
            }
            XCTAssertEqual(code.stringValue, "482 913")
            if let header = regeneration.superview as? NSStackView, headerWidth != nil {
                XCTAssertEqual(regeneration.frame.maxX, size, accuracy: 0.01)
                XCTAssertEqual(regeneration.frame.height, 27, accuracy: 0.01)
                let title = try XCTUnwrap(header.arrangedSubviews.first as? NSTextField)
                XCTAssertGreaterThanOrEqual(regeneration.frame.minX-title.alignmentRect(forFrame: title.frame).maxX, 8)
            }
        }
        code.setCode("137902"); XCTAssertEqual(code.stringValue, "137 902")
    }

    func testWrappedPairingCodeRetainsNativeTextSelectionWithoutChangingDigits() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 180),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let box = SharePairingCodeBox(), root = try XCTUnwrap(window.contentView)
        box.codeLabel.setCode("482913")
        box.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            box.topAnchor.constraint(equalTo: root.topAnchor, constant: -20),
            box.widthAnchor.constraint(equalToConstant: 280),
        ])
        for _ in 0..<8 { root.layoutSubtreeIfNeeded() }
        box.codeLabel.selectText(nil)
        let editor = try XCTUnwrap(box.codeLabel.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 4, length: 3))
        XCTAssertEqual(editor.string, "482 913")
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "913")
        XCTAssertFalse(editor.isEditable)
        XCTAssertEqual((editor.textStorage?.attribute(.kern, at: 0, effectiveRange: nil) as? NSNumber)?.doubleValue, 5)
        XCTAssertTrue(window.makeFirstResponder(nil))
        box.codeLabel.setCode("137902")
        XCTAssertEqual(box.codeLabel.stringValue, "137 902")
    }
}
