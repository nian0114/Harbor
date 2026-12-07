import XCTest
@testable import HarborKit

final class TabCloseFocusTests:XCTestCase {
    func testSessionsPreferTheNextSessionAcrossFixedAndEmptyPages() {
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.session,.other,.sftp,.session],closedIndex:3,closedKind:.session),5)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.session,.other],closedIndex:3,closedKind:.session),2)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.other],closedIndex:2,closedKind:.session),0)
    }
    func testClosingEitherOfTwoSessionsSelectsTheOther() {
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.session],closedIndex:2,closedKind:.session),2)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.session],closedIndex:3,closedKind:.session),2)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp],closedIndex:2,closedKind:.session),0)
    }
    func testNewTabsUseImmediateNeighboursAndSkipSftp() {
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.session,.sftp,.session],closedIndex:2,closedKind:.other),1)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp,.session],closedIndex:2,closedKind:.other),2)
        XCTAssertEqual(TabCloseFocus.next(in:[.vault,.sftp],closedIndex:2,closedKind:.other),0)
    }
    func testMissingVaultAndEmptyArraysHaveABoundedFallback() {
        XCTAssertNil(TabCloseFocus.next(in:[],closedIndex:0,closedKind:.session))
        XCTAssertEqual(TabCloseFocus.next(in:[.other,.sftp],closedIndex:2,closedKind:.session),0)
    }
}
