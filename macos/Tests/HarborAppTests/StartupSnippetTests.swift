import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class StartupSnippetTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func snippet(_ title: String) throws -> String {
        let object = try XCTUnwrap(hb_obj_new("snippet")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "title", title); hb_obj_set_str(object, "body", "printf startup")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        return hb_obj_id(object).str
    }

    func testFormUsesTitlesButPersistsIDsAcrossDuplicateTitlesAndRefresh() throws {
        let first = try snippet("Same title"), second = try snippet("Same title")
        defer { Vault.shared.delete(first); Vault.shared.delete(second) }
        var host = HostRec(id: ""); host.proto = "ssh"; host.address = "fixture.invalid"
        host.user = "fixture"; host.auth = "none"; host.snippetId = second
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 540, height: 640))
        form.fill(host)
        let popup = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-snippet" } as? NSPopUpButton)
        XCTAssertEqual(popup.itemArray.filter { $0.title == "Same title" }.count, 2)
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, second)
        let changed = try XCTUnwrap(Vault.shared.get(second)); defer { hb_obj_free(changed) }
        hb_obj_set_str(changed, "title", "Renamed startup"); Vault.shared.put(changed)
        NotificationCenter.default.post(name: .hbVaultChanged, object: nil, userInfo: ["type": "snippet"])
        XCTAssertEqual(popup.selectedItem?.title, "Renamed startup")
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, second)
        var saved: HostRec?
        form.onSave = { record, _ in saved = record }
        try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-save" } as? NSButton).performClick(nil)
        let draft = try XCTUnwrap(saved)
        XCTAssertEqual(draft.snippetId, second)
        let store = HostStore(), object = try XCTUnwrap(store.apply(draft))
        let hostID = hb_obj_id(object).str
        defer { Vault.shared.delete(hostID) }
        XCTAssertEqual(hb_obj_get_str(object, "startup_snippet").str, second)
        XCTAssertTrue(hb_obj_get_str(object, "snippet").str.isEmpty)
        store.reload()
        XCTAssertEqual(store.hosts.first { $0.id == hostID }?.snippetId, second)
    }

    func testConnectedStartupIsOncePerSessionAndNeverUsesTheFocusedPeer() throws {
        let id = try snippet("Startup")
        defer { Vault.shared.delete(id) }
        let store = HostStore()
        var host = HostRec(id: ""); host.proto = "ssh"; host.address = "fixture.invalid"; host.snippetId = id
        let object = try XCTUnwrap(store.apply(host)), hostID = hb_obj_id(object).str
        defer { Vault.shared.delete(hostID) }
        let first = Session(shell: "/bin/cat", rows: 8, cols: 60, scrollback: 10)
        let second = Session(shell: "/bin/cat", rows: 8, cols: 60, scrollback: 10)
        defer { first.close(); second.close() }
        let leaf = TermTab(title: "Startup target", view: NSView()); leaf.session = first
        let startup = StartupSnippet()
        let deadline = Date(timeIntervalSinceNow: 3)
        var previous: TerminalInputContext?
        var stable = false
        while Date() < deadline {
            let current = first.inputContext(pane: leaf.wsLeafId)
            if current.allowed && current == previous { stable = true; break }
            previous = current
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        XCTAssertTrue(stable)
        var delivered: [String] = []
        for _ in 0..<2 {
            startup.send(hostID: hostID, session: first, in: Vault.shared.vault) { snippetID in
                delivered.append(snippetID)
                let delivery = TerminalInputDelivery.capture(for: leaf)
                XCTAssertTrue(delivery?.deliver("printf startup", run: true) == true)
            }
        }
        XCTAssertEqual(delivered, [id])
        func screen(_ session: Session) -> String {
            let text = hb_vt_get_text(session.vt, 0, 0, 7, 59, false)
            defer { free(text) }
            return text.map { String(cString: $0) } ?? ""
        }
        let echoed = expectation(description: "Startup delivered to its original PTY")
        func poll() {
            if screen(first).components(separatedBy: "printf startup").count >= 3 { echoed.fulfill() }
            else if Date() >= deadline { echoed.fulfill() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll) }
        }
        poll(); wait(for: [echoed], timeout: 4)
        XCTAssertGreaterThanOrEqual(screen(first).components(separatedBy: "printf startup").count, 3)
        XCTAssertFalse(screen(second).contains("printf startup"))
        let delivery = try XCTUnwrap(TerminalInputDelivery.capture(for: leaf))
        XCTAssertEqual(delivery.scope.contexts.map(\.session), [first.inputIdentity])
        leaf.session = second
        XCTAssertFalse(delivery.deliver("stale-startup", run: true))
        startup.send(hostID: hostID, session: second, in: Vault.shared.vault) { delivered.append($0) }
        XCTAssertEqual(delivered, [id, id])
        startup.send(hostID: hostID, session: nil, in: Vault.shared.vault) { _ in XCTFail("No startup before a real session exists") }
    }

    func testLegacyTitlesResolveOnlyWhenUniqueAndCanonicalClearWins() throws {
        let title = "Legacy-" + UUID().uuidString, id = try snippet(title)
        defer { Vault.shared.delete(id) }
        let vault = try XCTUnwrap(Vault.shared.vault)
        let host = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(host) }
        hb_obj_set_str(host, "snippet", title)
        XCTAssertEqual(StartupSnippet.reference(in: host, vault: vault), id)
        let duplicate = try snippet(title); defer { Vault.shared.delete(duplicate) }
        XCTAssertEqual(StartupSnippet.reference(in: host, vault: vault), title)
        hb_obj_set_str(host, "snippet", id)
        XCTAssertEqual(StartupSnippet.reference(in: host, vault: vault), id)
        hb_obj_set_str(host, "startup_snippet", "")
        XCTAssertEqual(StartupSnippet.reference(in: host, vault: vault), "")
    }
}
