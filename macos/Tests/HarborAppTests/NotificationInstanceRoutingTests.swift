import AppKit
import XCTest
@testable import Harbor

final class NotificationInstanceRoutingTests:AppControllerTestCase {
    func testOnlyTheIssuingInstanceAcceptsAForwardedClick() throws {
        let source = NotificationInstanceRouter(), receiver = NotificationInstanceRouter(), other = NotificationInstanceRouter()
        let target = UUID(), id = UUID(), payload = source.register(notification:id,target:target)
        let activated = expectation(description:"Issuer handles the click")
        let acknowledged = expectation(description:"Receiver gets an issuer acknowledgement")
        source.onActivate = { info in
            XCTAssertEqual(info["notification"],id.uuidString); XCTAssertEqual(info["target"],target.uuidString)
            activated.fulfill()
        }
        receiver.onActivate = { _ in XCTFail("The receiving copy must not navigate locally") }
        other.onActivate = { _ in XCTFail("Unrelated instances must not activate") }
        receiver.activate(payload) { accepted in XCTAssertTrue(accepted); acknowledged.fulfill() }
        wait(for:[activated,acknowledged],timeout:4)
        withExtendedLifetime(other) {}
    }
    func testUnknownNotificationsChangedTargetsAndReusedProcessIdentityAreRejected() {
        let source = NotificationInstanceRouter(), receiver = NotificationInstanceRouter()
        let payload = source.register(notification:UUID(),target:UUID())
        source.onActivate = { _ in XCTFail("Invalid activations must not navigate") }
        for field in ["notification","target"] {
            var bad = payload; bad[field] = UUID().uuidString
            source.activate(bad) { XCTAssertFalse($0) }
        }
        var stale = payload; stale["launched"] = "0"
        receiver.activate(stale) { XCTAssertFalse($0) }
    }
    func testClickCrossesARealProcessBoundary() throws {
        if ProcessInfo.processInfo.environment["HARBOR_NOTIFICATION_WORKER"] != nil { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let child = Process(); child.executableURL = try XCTUnwrap(Bundle.main.executableURL)
        child.arguments = ["-XCTest","HarborAppTests.NotificationInstanceRoutingTests/testNotificationWorker",Bundle(for:Self.self).bundleURL.path]
        child.environment = ProcessInfo.processInfo.environment.merging(["HARBOR_NOTIFICATION_WORKER":directory.path]) { _,new in new }
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run(); defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
        let payloadFile = directory.appendingPathComponent("payload.json"), result = directory.appendingPathComponent("activated")
        let deadline = Date(timeIntervalSinceNow:6)
        while !FileManager.default.fileExists(atPath:payloadFile.path) && Date() < deadline && child.isRunning {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        let info = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:payloadFile))
        XCTAssertNotEqual(info["pid"],String(ProcessInfo.processInfo.processIdentifier))
        let receiver = NotificationInstanceRouter(), done = expectation(description:"Other process acknowledges its notification")
        receiver.activate(info) { XCTAssertTrue($0); done.fulfill() }
        wait(for:[done],timeout:4)
        XCTAssertEqual(try String(contentsOf:result),info["target"])
    }
    func testNotificationWorker() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_NOTIFICATION_WORKER"] else { return }
        let directory = URL(fileURLWithPath:path), source = NotificationInstanceRouter()
        var activated = false
        source.onActivate = { info in
            try? info["target"]?.write(to:directory.appendingPathComponent("activated"),atomically:true,encoding:.utf8)
            activated = true
        }
        let info = source.register(notification:UUID(),target:UUID())
        try JSONEncoder().encode(info).write(to:directory.appendingPathComponent("payload.json"),options:.atomic)
        let deadline = Date(timeIntervalSinceNow:9)
        while !activated && Date() < deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
        // Keep the observer alive long enough to send the acknowledgement.
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        XCTAssertTrue(activated)
    }
}
