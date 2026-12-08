import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AccountInputFocusTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func mount() -> (NSWindow, AccountPage) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = AccountPage(frame: window.contentView!.bounds)
        window.contentView = page
        for _ in 0..<4 { page.layoutSubtreeIfNeeded() }
        return (window, page)
    }
    func testAllLoginFieldsUseOneVisibleFocusOutlineAndPreserveNativeEditing() throws {
        let (window, page) = mount(); defer { window.close() }
        let fields = descendants(page).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        XCTAssertEqual(fields.count, 3)
        XCTAssertFalse(fields.contains { $0.accessibilityIdentifier() == "account-server" })
        let boxes = try fields.map { try XCTUnwrap($0.superview as? ModalFieldBox) }
        let email = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "account-email" })
        let secret = try XCTUnwrap(fields.first { $0 is NSSecureTextField })
        email.stringValue = "draft@example.invalid"; secret.stringValue = "local test only"
        for (i, field) in fields.enumerated() {
            XCTAssertTrue(window.makeFirstResponder(field))
            NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
            XCTAssertTrue(boxes[i].isInputFocused)
            XCTAssertEqual(boxes.filter(\.isInputFocused).count, 1)
            XCTAssertEqual(boxes[i].layer?.borderColor, Theme.blue.color.cgColor)
            let halo = try XCTUnwrap(boxes[i].layer?.sublayers?.first { $0.borderWidth == 3 })
            XCTAssertFalse(halo.isHidden)
            XCTAssertEqual(halo.borderColor?.alpha ?? 0, Theme.c("accent-ring").a, accuracy: 0.001)
        }
        window.makeFirstResponder(nil)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertFalse(boxes.contains(where: \.isInputFocused))
        XCTAssertEqual(email.stringValue, "draft@example.invalid")
        XCTAssertEqual(secret.stringValue, "local test only")
    }
    func testLoginInputPaddingAndHeightStayConsistentWhenTheCardShrinks() throws {
        let (window, page) = mount(); defer { window.close() }
        for width: CGFloat in [900, 500, 900] {
            window.setContentSize(NSSize(width: width, height: 700))
            for _ in 0..<4 { page.layoutSubtreeIfNeeded() }
            for field in descendants(page).compactMap({ $0 as? NSTextField }).filter(\.isEditable) {
                let box = try XCTUnwrap(field.superview as? ModalFieldBox)
                let alignment = field.alignmentRect(forFrame: field.frame)
                XCTAssertEqual(box.frame.height, 36, accuracy: 0.5)
                XCTAssertEqual(alignment.minX, 13, accuracy: 0.5)
                XCTAssertEqual(box.bounds.width - alignment.maxX, 13, accuracy: 0.5)
                XCTAssertEqual(field.font?.pointSize, 13)
                XCTAssertGreaterThan(box.frame.width, 200)
            }
        }
    }
    func testServerConfigurationSavesWithoutSigningInAndSurvivesLogout() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_DATA_DIR"] != nil else {
            throw XCTSkip("Requires isolated account data")
        }
        let service=SyncService.shared,original=service.configuredServer
        guard service.state == .signedOut else { throw XCTSkip("Requires a signed-out account") }
        defer { _=service.configureServer(original) }
        XCTAssertFalse(service.configureServer("http://sync.example.invalid"))
        XCTAssertEqual(service.configuredServer,original)
        XCTAssertTrue(service.configureServer("https://sync.example.invalid/"))
        XCTAssertEqual(service.configuredServer,"https://sync.example.invalid")
        XCTAssertEqual(SyncServerConfiguration(directory:Vault.shared.dataDir).server,service.configuredServer)
        XCTAssertEqual(service.state,.signedOut);XCTAssertNil(service.email);XCTAssertFalse(service.isBusy)
        XCTAssertTrue(service.logout(false))
        XCTAssertEqual(service.configuredServer,"https://sync.example.invalid")
    }
}
