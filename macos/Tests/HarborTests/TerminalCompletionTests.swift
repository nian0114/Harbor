import XCTest
@testable import HarborKit

final class TerminalCompletionTests:XCTestCase {
    func testHistoryPriorityAndCommandFallback() {
        var input=TerminalCompletionInput();input.insert("gi")
        XCTAssertEqual(input.suggestion(history:["git status"],commands:["git"]),"t status")
        XCTAssertEqual(input.suggestion(history:[],commands:["git"]),"t")
        input.insert("t s")
        XCTAssertNil(input.suggestion(history:[],commands:["git status"]))
        XCTAssertEqual(input.suggestion(history:["git status"],commands:[]),"tatus")
    }
    func testNavigationAndMultilineFailClosed() {
        var input=TerminalCompletionInput();input.insert("ec")
        input.invalidate();input.insert("ho")
        XCTAssertNil(input.suggestion(history:["echo hello"],commands:[]))
        input.reset();input.insert("ec\nwhoami")
        XCTAssertFalse(input.known)
        input.reset();input.insert("ec")
        XCTAssertNil(input.suggestion(history:["echo hi\nrm file"],commands:[]))
    }
    func testDismissDeleteAndNoImplicitEnter() {
        var input=TerminalCompletionInput();input.insert("ech")
        input.dismiss();XCTAssertNil(input.suggestion(history:[],commands:["echo"]))
        input.backspace();XCTAssertEqual(input.suggestion(history:[],commands:["echo"]),"ho")
        input.reset();input.insert(" e")
        XCTAssertNil(input.suggestion(history:[" echo"],commands:[]))
    }
    func testPathNamesAreBoundedFilteredAndDeduplicated() {
        XCTAssertEqual(TerminalCompletionInput.commandNames("git\ngit\n../evil\nname with spaces\nssh-keygen\n"),["git","ssh-keygen"])
    }
}
