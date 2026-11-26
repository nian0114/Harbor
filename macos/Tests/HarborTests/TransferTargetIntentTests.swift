import XCTest
@testable import HarborKit

final class TransferTargetIntentTests: XCTestCase {
    func testCancelBeforeOrDuringConnectionNeverResumes() {
        let generation = UUID(), choosing = TransferTargetIntent()
        choosing.cancel()
        XCTAssertFalse(choosing.connect(to: .local, generation: generation))
        XCTAssertFalse(choosing.consume(target: .local, generation: generation))
        let connecting = TransferTargetIntent()
        XCTAssertTrue(connecting.connect(to: .ssh("one"), generation: generation))
        connecting.cancel()
        XCTAssertFalse(connecting.consume(target: .ssh("one"), generation: generation))
    }
    func testOnlyChosenHostAndGenerationCanResumeExactlyOnce() {
        let intent = TransferTargetIntent(), generation = UUID()
        XCTAssertTrue(intent.connect(to: .ssh("one"), generation: generation))
        XCTAssertFalse(intent.connect(to: .ssh("two"), generation: UUID()))
        XCTAssertFalse(intent.consume(target: .ssh("two"), generation: generation))
        XCTAssertFalse(intent.consume(target: .ssh("one"), generation: UUID()))
        XCTAssertTrue(intent.consume(target: .ssh("one"), generation: generation))
        XCTAssertFalse(intent.consume(target: .ssh("one"), generation: generation))
    }
    func testLocalDestinationUsesTheSameConnectionGenerationGuard() {
        let intent = TransferTargetIntent(), generation = UUID()
        XCTAssertTrue(intent.connect(to: .local, generation: generation))
        XCTAssertFalse(intent.consume(target: .local, generation: UUID()))
        XCTAssertTrue(intent.consume(target: .local, generation: generation))
    }
}
