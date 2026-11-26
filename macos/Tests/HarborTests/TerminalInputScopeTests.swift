import XCTest
@testable import HarborKit

final class TerminalInputScopeTests: XCTestCase {
    private let pane = UUID(), session = UUID()
    private func context(_ state: TerminalInputContext.State = .idle, revision: UInt64 = 1,
                         session: UUID? = nil) -> TerminalInputContext {
        TerminalInputContext(pane: pane, session: session ?? self.session, state: state, revision: revision)
    }
    func testUnavailableAndSensitiveContextsCannotBeAuthorized() {
        for state: TerminalInputContext.State in [.ended, .connecting, .sensitive] {
            XCTAssertNil(TerminalInputScope([context(state)]))
        }
        XCTAssertNil(TerminalInputScope([]))
        XCTAssertNil(TerminalInputScope([context(), context()]))
    }
    func testBusyAndUnknownRequireExplicitConfirmation() throws {
        XCTAssertFalse(try XCTUnwrap(TerminalInputScope([context()])).needsConfirmation)
        for state: TerminalInputContext.State in [.busy, .unknown] {
            XCTAssertTrue(try XCTUnwrap(TerminalInputScope([context(state)])).needsConfirmation)
        }
    }
    func testRestartOrNewCommandCannotInheritOldAuthorization() throws {
        let scope = try XCTUnwrap(TerminalInputScope([context()]))
        XCTAssertTrue(scope.matches([context()]))
        XCTAssertFalse(scope.matches([context(session: UUID())]))
        XCTAssertFalse(scope.matches([context(revision: 3)])) // busy and back to idle
        XCTAssertFalse(scope.matches([context(.sensitive)]))
        XCTAssertFalse(scope.matches([]))
    }
    func testTargetOrderIsIrrelevantButMembershipIsExact() throws {
        let other = TerminalInputContext(pane: UUID(), session: UUID(), state: .unknown, revision: 2)
        let scope = try XCTUnwrap(TerminalInputScope([context(), other]))
        XCTAssertTrue(scope.matches([other, context()]))
        XCTAssertFalse(scope.matches([context()]))
        XCTAssertFalse(scope.matches([context(), other, context(session: UUID())]))
    }
}
