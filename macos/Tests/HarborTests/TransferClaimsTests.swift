import XCTest
@testable import HarborKit

final class TransferClaimsTests: XCTestCase {
    private func location(_ path: String, host: String = "one") -> TransferLocation {
        TransferLocation(storage: .remote(host), path: path)
    }
    func testPendingAndRunningCopiesShareTheSameReservation() {
        let claims = TransferClaims(), owner = UUID()
        let key = TransferClaims.Key(source: location("/a/file"), destination: location("/b/file"))
        XCTAssertNil(claims.reserve(key, owner: owner))
        XCTAssertEqual(claims.reserve(key, owner: UUID()), .duplicate)
        claims.release(UUID())
        XCTAssertEqual(claims.reserve(key, owner: UUID()), .duplicate)
        claims.release(owner)
        XCTAssertNil(claims.reserve(key, owner: UUID()))
    }
    func testDifferentSourcesCannotConcurrentlyOverwriteOneDestination() {
        let claims = TransferClaims()
        let dest = location("/out/file")
        XCTAssertNil(claims.reserve(.init(source: location("/a/file"), destination: dest), owner: UUID()))
        XCTAssertEqual(claims.reserve(.init(source: location("/b/file"), destination: dest), owner: UUID()), .destinationBusy)
        XCTAssertNil(claims.reserve(.init(source: location("/a/file"), destination: location("/other/file")), owner: UUID()))
        XCTAssertNil(claims.reserve(.init(source: location("/a/file"), destination: location("/out/file", host: "two")), owner: UUID()))
    }
    func testRemotePathsNormalizeLexicallyWithoutResolvingOnTheClient() {
        XCTAssertEqual(location("/a//b/../file"), location("/a/file"))
        XCTAssertEqual(location("/../../file"), location("/file"))
        XCTAssertEqual(location("/~/file").path, "/~/file")
    }
    func testLocalAliasesResolveToOneDestination() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("real"), alias = dir.appendingPathComponent("alias")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        XCTAssertEqual(TransferLocation(storage: .local, path: real.appendingPathComponent("file").path),
                       TransferLocation(storage: .local, path: alias.appendingPathComponent("file").path))
    }
}
