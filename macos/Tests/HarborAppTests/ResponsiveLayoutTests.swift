import AppKit
import XCTest
@testable import Harbor

final class ResponsiveLayoutTests: XCTestCase {
    private func fixture(equalHeightInRow: Bool = false) -> (NSWindow, VPanelColumns, NSView, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let left = NSView(), right = NSView()
        left.heightAnchor.constraint(equalToConstant: 120).isActive = true
        let preferred = right.heightAnchor.constraint(equalToConstant: 80)
        preferred.priority = .defaultHigh
        preferred.isActive = true
        let columns = VPanelColumns(left: left, right: right, equalHeightInRow: equalHeightInRow)
        columns.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(columns)
        NSLayoutConstraint.activate([
            columns.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 18),
            columns.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 20),
            columns.widthAnchor.constraint(equalToConstant: 1164),
        ])
        return (window, columns, left, right)
    }
    private func settle(_ root: NSView) {
        for _ in 0..<4 { root.needsLayout = true; root.layoutSubtreeIfNeeded() }
    }
    func testAccountColumnsMatchHeightsOnlyWhenSideBySide() {
        let (window, _, left, right) = fixture(equalHeightInRow: true)
        for width: CGFloat in [1400, 900, 1400] {
            window.setContentSize(NSSize(width: width, height: 600))
            settle(window.contentView!)
            XCTAssertEqual(left.frame.height, 120, accuracy: 0.5)
            XCTAssertEqual(right.frame.height, width > 900 ? 120 : 80, accuracy: 0.5)
        }
    }
    func testColumnsFillRowEquallyAndAlignAtTop() {
        let (window, columns, left, right) = fixture()
        settle(window.contentView!)
        XCTAssertEqual(columns.orientation, .horizontal)
        XCTAssertEqual(left.frame.width, 575, accuracy: 0.5)
        XCTAssertEqual(right.frame.width, 575, accuracy: 0.5)
        XCTAssertEqual(right.frame.minX - left.frame.maxX, 14, accuracy: 0.5)
        XCTAssertEqual(left.frame.minY, right.frame.minY, accuracy: 0.5)
        withExtendedLifetime(window) {}
    }
    func testBreakpointUsesWindowWidthEvenWhenContentWidthDoesNotChange() {
        let (window, columns, left, right) = fixture()
        // Deliberately keep the same narrow content width on either side of
        // the boundary: a hidden sidebar must not decide the media query.
        columns.constraints.first { $0.firstAttribute == .width && $0.secondItem == nil }!.constant = 665
        for width: CGFloat in [901, 900, 640, 900, 901, 1400] {
            window.setContentSize(NSSize(width: width, height: 480))
            settle(window.contentView!)
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
            XCTAssertEqual(columns.orientation, width <= 900 ? .vertical : .horizontal)
            if width <= 900 {
                XCTAssertEqual(left.frame.width, columns.bounds.width, accuracy: 0.5)
                XCTAssertEqual(right.frame.width, columns.bounds.width, accuracy: 0.5)
                XCTAssertEqual(right.frame.minY - left.frame.maxY, 14, accuracy: 0.5)
                XCTAssertEqual(left.frame.height, 120, accuracy: 0.5)
                XCTAssertEqual(right.frame.height, 80, accuracy: 0.5)
            }
        }
        withExtendedLifetime(window) {}
    }

    func testSidebarBoundaryPreservesManualVisibilityAndInputFocus() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 480),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        let vault = VaultTab()
        vault.view.frame = window.contentView!.bounds
        vault.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(vault.view)
        let input = NSTextField(frame: NSRect(x: 5, y: 5, width: 200, height: 24))
        vault.sectionArea.addSubview(input)
        window.makeFirstResponder(input)
        let responder = window.firstResponder
        for width: CGFloat in [900, 901, 640, 1400, 900] {
            window.setContentSize(NSSize(width: width, height: 480))
            settle(window.contentView!)
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
            XCTAssertEqual(vault.sidebar.bounds.width, width <= 900 ? 62 : 200, accuracy: 0.5)
            XCTAssertEqual(vault.sidebar.compact, width <= 900)
            XCTAssertTrue(window.firstResponder === responder)
        }
        vault.toggleSidebar()
        window.setContentSize(NSSize(width: 1400, height: 480))
        settle(window.contentView!)
        XCTAssertFalse(vault.sidebarVisible)
        XCTAssertTrue(vault.sidebar.isHidden)
        XCTAssertEqual(vault.sectionArea.bounds.width, 1400, accuracy: 0.5)
        vault.toggleSidebar(); settle(window.contentView!)
        XCTAssertEqual(vault.sectionArea.bounds.width, 1200, accuracy: 0.5)
        withExtendedLifetime(window) {}
    }

    func testRealAppearanceControlsAllowNineHundredAndOnePointWindow() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        let vault = VaultTab()
        vault.view.frame = window.contentView!.bounds
        vault.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(vault.view)
        settle(window.contentView!)
        vault.showSection(7)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let columns = try XCTUnwrap(descendants(vault.view).compactMap { $0 as? VPanelColumns }.first)
        for width: CGFloat in [1400, 901, 900, 640, 901, 1400] {
            window.setContentSize(NSSize(width: width, height: 480))
            settle(window.contentView!)
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
            XCTAssertEqual(columns.orientation, width <= 900 ? .vertical : .horizontal)
            let panels = columns.arrangedSubviews
            let expected = width <= 900 ? columns.bounds.width : (columns.bounds.width-14)/2
            XCTAssertEqual(panels[0].frame.width, expected, accuracy: 1)
            XCTAssertEqual(panels[1].frame.width, expected, accuracy: 1)
            let preview = try XCTUnwrap(panels[1] as? VPanel)
            let last = try XCTUnwrap(preview.arrangedSubviews.last)
            XCTAssertEqual(preview.bounds.height - last.frame.maxY, 19, accuracy: 1,
                           "The preview panel must end at its content, not stretch to the theme column")
            if width > 900 {
                XCTAssertEqual(panels[0].frame.minY, preview.frame.minY, accuracy: 1)
                XCTAssertLessThan(preview.bounds.height, panels[0].bounds.height)
            }
            let toggle = try XCTUnwrap(descendants(panels[0]).compactMap { $0 as? VSwitch }.first)
            let toggleRect = toggle.convert(toggle.bounds, to: panels[0])
            XCTAssertEqual(panels[0].bounds.width-toggleRect.maxX, 19, accuracy: 0.5)
        }
        withExtendedLifetime(window) {}
    }
}
