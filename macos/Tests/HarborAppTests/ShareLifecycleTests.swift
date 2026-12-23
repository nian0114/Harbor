import AppKit
import CHarbor
import CryptoKit
import Darwin
import HarborKit
import XCTest
@testable import Harbor

private final class LoopbackWebSocketFixture: @unchecked Sendable {
    let port: Int
    var onConnected: (() -> Void)?
    var onClosed: (() -> Void)?
    private let listenFD: Int32
    private let lock = NSLock()
    private var clientFD: Int32 = -1
    private var stopped = false
    private var didClose = false

    var baseURL: String { "http://127.0.0.1:\(port)" }
    var closed: Bool {
        lock.lock(); defer { lock.unlock() }; return didClose
    }

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.ENOSYS) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes,
                   socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 4) == 0 else {
            Darwin.close(fd); throw POSIXError(.EADDRNOTAVAIL)
        }
        var named = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &named) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &size)
            }
        }
        guard got == 0 else { Darwin.close(fd); throw POSIXError(.EIO) }
        port = Int(UInt16(bigEndian: named.sin_port))
        listenFD = fd
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        let client = clientFD
        clientFD = -1
        lock.unlock()
        shutdown(listenFD, SHUT_RDWR)
        Darwin.close(listenFD)
        if client >= 0 {
            shutdown(client, SHUT_RDWR)
            Darwin.close(client)
        }
    }

    deinit { stop() }

    private func acceptLoop() {
        let client = accept(listenFD, nil, nil)
        if client < 0 { return }
        lock.lock()
        let isStopped = stopped
        if !isStopped { clientFD = client }
        lock.unlock()
        if isStopped { Darwin.close(client); return }
        handle(client)
    }

    private func handle(_ client: Int32) {
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes,
                   socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                   socklen_t(MemoryLayout<timeval>.size))
        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while request.count < 16384 &&
                request.range(of: Data("\r\n\r\n".utf8)) == nil {
            let n = recv(client, &buffer, buffer.count, 0)
            if n <= 0 { return }
            request.append(contentsOf: buffer.prefix(n))
        }
        guard let boundary = request.range(of: Data("\r\n\r\n".utf8)),
              let text = String(data: request[..<boundary.lowerBound],
                                encoding: .utf8) else { return }
        var key = ""
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].lowercased() == "sec-websocket-key" {
                key = line[line.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        guard !key.isEmpty else { return }
        let accept = Data(Insecure.SHA1.hash(data: Data(
            (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)))
            .base64EncodedString()
        let response = "HTTP/1.1 101 Switching Protocols\r\n" +
            "Upgrade: websocket\r\nConnection: Upgrade\r\n" +
            "Sec-WebSocket-Accept: \(accept)\r\n\r\n"
        guard sendAll(client, Data(response.utf8)),
              sendAll(client, Data([0x82, 0x00])) else { return }
        onConnected?()
        timeout = timeval(tv_sec: 0, tv_usec: 50_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                   socklen_t(MemoryLayout<timeval>.size))
        while true {
            lock.lock()
            let isStopped = stopped
            lock.unlock()
            if isStopped { return }
            let n = recv(client, &buffer, buffer.count, 0)
            if n == 0 { break }
            if n < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }
            if (buffer[0] & 0x0f) == 8 { break }
        }
        lock.lock()
        let first = !didClose
        didClose = true
        lock.unlock()
        if first { onClosed?() }
    }

    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, base.advanced(by: sent),
                                    raw.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }
}

final class ShareLifecycleTests: XCTestCase {
    func testStopKeepsOwnerTransportUntilDeleteIsAcknowledged() throws {
        let fixture = try LoopbackWebSocketFixture()
        defer { fixture.stop() }
        let connected = expectation(description: "owner WebSocket connected")
        let closed = expectation(description: "owner WebSocket closed")
        closed.assertForOverFulfill = false
        fixture.onConnected = { connected.fulfill() }
        fixture.onClosed = { closed.fulfill() }
        var deleteCallback: ((Int, String?) -> Void)?
        let deleteRequested = expectation(description: "DELETE requested")
        var methods: [String] = []
        let account = ShareService.Account(signedIn: { true },
            server: { fixture.baseURL }, token: { "isolated-test" },
            copyKey: { $0 = [UInt8](repeating: 5, count: 32); return true },
            deviceId: { "test-device" }, deviceName: { "Lifecycle regression" })
        let service = ShareService(account: account) { method, _, _, _, callback in
            methods.append(method)
            if method == "POST" {
                callback?(200, nil)
            } else if method == "DELETE" {
                deleteCallback = callback
                deleteRequested.fulfill()
            }
        }
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80,
                              scrollback: 100)
        defer { session.close(); session.free_() }
        let started = expectation(description: "share started")
        var startedShare: String?
        service.start(sess: session, title: "Local", host: "localhost",
                      mode: HB_SHARE_VIEW) { shareId, error in
            XCTAssertNil(error)
            startedShare = shareId
            started.fulfill()
        }
        wait(for: [connected, started], timeout: 3)
        let id = try XCTUnwrap(startedShare)
        XCTAssertEqual(methods, ["POST"])
        var results: [ShareStopOperation.Result] = []
        service.stop(id) { results.append($0) }
        wait(for: [deleteRequested], timeout: 2)
        XCTAssertTrue(results.isEmpty)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertFalse(fixture.closed)
        deleteCallback?(200, nil)
        XCTAssertEqual(results, [.confirmed])
        wait(for: [closed], timeout: 2)
        XCTAssertTrue(fixture.closed)
        XCTAssertNil(service.shareForSession(session))
    }

    func testStopWaitsForServerAndCoalescesReentrantObservers() {
        let operation = ShareStopOperation()
        var results: [ShareStopOperation.Result] = []
        operation.observe { result in
            results.append(result)
            operation.observe { results.append($0) }
            operation.finish(status: 500)
        }
        operation.observe { results.append($0) }
        XCTAssertTrue(results.isEmpty)
        operation.finish(status: 200)
        operation.finish(status: 0)
        XCTAssertEqual(results, [.confirmed, .confirmed, .confirmed])
    }

    func testNetworkAuthAndServerFailuresNeverClaimRemoteDisconnection() {
        for status in [0, 401, 403, 404, 500, 204] {
            let operation = ShareStopOperation()
            var result: ShareStopOperation.Result?
            operation.observe { result = $0 }
            operation.finish(status: status)
            XCTAssertEqual(result, .localOnly(status: status))
            XCTAssertTrue(result?.isWarning == true)
            XCTAssertTrue(result?.message == L("本机已停止共享；服务端尚未确认结束，请检查网络或账号状态。"))
        }
    }

    func testStoppingMissingShareDoesNotReportServerConfirmed() {
        var result: ShareStopOperation.Result?
        ShareService.shared.stop("absent-lifecycle-test") { result = $0 }
        XCTAssertEqual(result, .alreadyStopped)
    }

    func testModeChangeOnEndedShareReportsFailureWithoutSuccess() {
        var called = false
        ShareService.shared.setMode("absent-lifecycle-test", HB_SHARE_COLLAB) { error in
            called = true; XCTAssertNotNil(error)
        }
        XCTAssertTrue(called)
    }

    func testCancelledPendingPostDeletesOnlyAfterCreationAndNeverMarksActive() throws {
        var requests: [(String, String, ((Int, String?) -> Void)?)] = []
        let account = ShareService.Account(signedIn: { true }, server: { "http://127.0.0.1:1" },
            token: { "isolated-test" }, copyKey: { $0 = [UInt8](repeating: 7, count: 32); return true },
            deviceId: { "test-device" }, deviceName: { "Lifecycle regression" })
        let service = ShareService(account: account) { method, path, _, _, callback in
            requests.append((method, path, callback))
        }
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_() }
        var startErrors = 0, stopResults: [ShareStopOperation.Result] = []
        service.start(sess: session, title: "Local", host: "localhost", mode: HB_SHARE_VIEW) { sid, error in
            XCTAssertNil(sid); XCTAssertNotNil(error); startErrors += 1
        }
        let id = try XCTUnwrap(service.shareForSession(session))
        var duplicateResults = 0
        service.start(sess: session, title: "Duplicate", host: "localhost", mode: HB_SHARE_COLLAB) { sid, error in
            XCTAssertNil(sid); XCTAssertNotNil(error); duplicateResults += 1
        }
        XCTAssertEqual(duplicateResults, 0)
        XCTAssertFalse(service.sessionShared(session))
        XCTAssertEqual(requests.map { $0.0 }, ["POST"])
        service.stop(id) { stopResults.append($0) }
        service.stop(id) { stopResults.append($0) }
        XCTAssertNil(service.shareForSession(session))
        XCTAssertEqual(startErrors, 1)
        XCTAssertEqual(duplicateResults, 1)
        XCTAssertTrue(stopResults.isEmpty)
        XCTAssertEqual(requests.map { $0.0 }, ["POST"])
        requests[0].2?(200, nil)
        XCTAssertEqual(requests.map { $0.0 }, ["POST", "DELETE"])
        XCTAssertEqual(requests[1].1, "/v1/shares/" + id)
        requests[1].2?(403, nil)
        XCTAssertEqual(stopResults, [.localOnly(status: 403), .localOnly(status: 403)])
        XCTAssertFalse(service.sessionShared(session))
    }

    func testFailedPostAfterCancellationCompletesWithoutDeletingUncreatedShare() throws {
        var post: ((Int, String?) -> Void)?
        var methods: [String] = []
        let account = ShareService.Account(signedIn: { true }, server: { nil }, token: { "test" },
            copyKey: { $0 = [UInt8](repeating: 9, count: 32); return true }, deviceId: { nil }, deviceName: { "Test" })
        let service = ShareService(account: account) { method, _, _, _, cb in methods.append(method); post = cb }
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_() }
        service.start(sess: session, title: "Local", host: "localhost", mode: HB_SHARE_VIEW)
        let id = try XCTUnwrap(service.shareForSession(session))
        var result: ShareStopOperation.Result?
        service.stop(id) { result = $0 }
        XCTAssertNil(result)
        post?(500, nil)
        XCTAssertEqual(result, .localOnly(status: 0))
        XCTAssertEqual(methods, ["POST"])
    }

}
