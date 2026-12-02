import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteOnboardingTests: XCTestCase {
    private func host(_ proto: String, user: String = "") -> HostRec {
        var h = HostRec(id: ""); h.proto = proto; h.address = "127.0.0.1"
        h.port = proto == "rdp" ? 3389 : 5900; h.user = user; h.auth = "ask"
        return h
    }
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testRemoteUsernamePrecedesNetworkAndUsesDesktopEndpoint() throws {
        for proto in ["rdp", "vnc"] {
            let page = SSHOnboardingPage(host: host(proto), persistence: QuickSSHHostStore(vault: nil))
            defer { page.invalidate() }
            var calls: [HostRec] = []; page.onConnect = { calls.append($0); XCTAssertNil($1) }
            XCTAssertEqual(page.phase, .username)
            XCTAssertEqual(page.progress.model.map(\.icon), ["stepUser", "stepDesktop"])
            page.username.stringValue = " \n "; page.submit(save: false); XCTAssertTrue(calls.isEmpty)
            page.username.stringValue = " fixture "; page.submit(save: false)
            XCTAssertEqual(calls.count, 1); XCTAssertEqual(calls[0].proto, proto)
            XCTAssertEqual(calls[0].user, "fixture"); XCTAssertEqual(page.phase, .connecting)
            page.beginConnection(); XCTAssertEqual(calls.count, 1)
        }
    }
    func testTunnelAndRetriesInsertStableStagesAndThirdRejectionIsTerminal() throws {
        let page = SSHOnboardingPage(host: host("rdp", user: "fixture"), persistence: QuickSSHHostStore(vault: nil))
        defer { page.invalidate() }
        page.remoteTunnel(ready: false)
        XCTAssertEqual(page.progress.model.map(\.key), ["plug", "tunnel", "term"])
        page.remoteTunnel(ready: true)
        var replies: [String?] = []
        for attempt in 1...3 {
            page.remoteAuthentication(rejected: attempt > 1) { replies.append($0) }
            XCTAssertEqual(page.phase, .authentication); XCTAssertEqual(page.authAttempt, attempt)
            XCTAssertEqual(page.progress.model.filter { $0.key.hasPrefix("auth-") }.count, attempt)
            page.passwordBox.stringValue = "disposable-wrong-\(attempt)"
            page.submit(save: true)
        }
        XCTAssertEqual(replies.count, 3)
        page.remoteAuthentication(rejected: true) { _ in XCTFail("A fourth credential must not be requested") }
        XCTAssertEqual(page.phase, .failed)
        XCTAssertEqual(page.progress.model.last?.icon, "stepFail")
        let settings = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "rd-onboarding-settings" })
        XCTAssertFalse(settings.isHiddenOrHasHiddenAncestor)
        page.passwordBox.stringValue = "must not send"; page.submit(save: true)
        XCTAssertEqual(replies.count, 3)
        var resets = 0, connects = 0
        page.onReset = { resets += 1 }; page.onConnect = { _, _ in connects += 1 }
        page.startOver()
        XCTAssertEqual(resets, 1); XCTAssertEqual(connects, 1)
        XCTAssertEqual(page.authAttempt, 0); XCTAssertEqual(page.passwordBox.stringValue, "")
        XCTAssertEqual(page.progress.model.map(\.key), ["plug", "term"])
    }
    func testRemotePageHasNoPublicKeyChoiceAndCancelAnswersPendingPromptOnce() throws {
        let page = SSHOnboardingPage(host: host("vnc", user: "fixture"), persistence: QuickSSHHostStore(vault: nil))
        var answers: [String?] = []
        page.remoteAuthentication { answers.append($0) }
        let passwordMode = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-password-mode" })
        XCTAssertTrue(passwordMode.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(page.keyPicker.isHiddenOrHasHiddenAncestor)
        page.invalidate(); page.invalidate()
        XCTAssertEqual(answers.count, 1); XCTAssertNil(answers[0])
    }
    func testRemoteCredentialSavePreservesConcurrentSettingsAndRejectsChangedTunnel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var vault: OpaquePointer?; let key = [UInt8](repeating: 0x5a, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(directory.appendingPathComponent("vault.db").path,$0.baseAddress,&vault) }, HB_OK)
        defer { hb_vault_close(vault); try? FileManager.default.removeItem(at: directory) }
        let store = HostStore(vault: vault), persistence = QuickSSHHostStore(vault: vault)
        var h = host("rdp", user: "fixture")
        h.id = hb_obj_id(try XCTUnwrap(store.apply(h))).str
        let page = SSHOnboardingPage(host: h, persistence: persistence)
        defer { page.invalidate() }
        page.remoteAuthentication { _ in }
        page.passwordBox.stringValue = "isolated-accepted"; page.submit(save: true)
        XCTAssertNil(hb_vault_get_secret(vault,h.id,"password"))
        var concurrent = h; concurrent.name = "Concurrent name"; concurrent.remote.colorDepth = 16
        XCTAssertNotNil(store.apply(concurrent))
        page.connected()
        let secret = try XCTUnwrap(hb_vault_get_secret(vault,h.id,"password")); defer { hb_secret_free(secret) }
        XCTAssertEqual(secret.str, "isolated-accepted")
        store.reload(); XCTAssertEqual(store.hosts[0].name, "Concurrent name")
        XCTAssertEqual(store.hosts[0].remote.colorDepth, 16)
        concurrent.via = "different-jump"; concurrent.tunnel = "ssh"
        XCTAssertNotNil(store.apply(concurrent)); XCTAssertFalse(persistence.matchesTarget(h))
        if case .failure(.host) = persistence.save(h,password:"must-not-replace",credentialsOnly:true) {} else { XCTFail("Changed tunnel accepted") }
    }
}
