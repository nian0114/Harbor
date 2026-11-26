import AppKit
import XCTest
@testable import Harbor

final class DialogAccessoryTests: XCTestCase {
    func testZeroFrameConstrainedFormHasVisibleBounds() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField()
        let body = NSScrollView()
        let field = NSTextView()
        body.documentView = field
        let footer = NSButton(checkboxWithTitle: "Run", target: nil, action: nil)
        for view in [title, body, footer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 380),
            title.topAnchor.constraint(equalTo: root.topAnchor),
            body.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            body.heightAnchor.constraint(equalToConstant: 120),
            footer.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 8),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        DialogRegistry.sizeAccessory(root)
        XCTAssertEqual(root.frame.width, 380)
        XCTAssertGreaterThan(root.frame.height, 150)
        XCTAssertTrue(root.bounds.contains(title.frame))
        XCTAssertTrue(root.bounds.contains(body.frame))
        XCTAssertTrue(root.bounds.contains(footer.frame))
        XCTAssertTrue(root.translatesAutoresizingMaskIntoConstraints)
    }

    func testStackAccessoryGetsIntrinsicHeight() {
        let root = NSStackView(views: [
            NSTextField(labelWithString: "Owner Group Other"),
            NSButton(checkboxWithTitle: "Permission", target: nil, action: nil),
            NSTextField(string: "755"),
        ])
        root.orientation = .vertical
        root.spacing = 10
        DialogRegistry.sizeAccessory(root)
        XCTAssertGreaterThan(root.frame.width, 50)
        XCTAssertGreaterThan(root.frame.height, 60)
    }

    func testExplicitFrameAccessoryIsPreserved() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 104))
        let field = NSTextField(frame: NSRect(x: 0, y: 70, width: 240, height: 22))
        root.addSubview(field)
        DialogRegistry.sizeAccessory(root)
        XCTAssertEqual(root.frame.size, NSSize(width: 260, height: 104))
        XCTAssertTrue(root.bounds.contains(field.frame))
    }
}
