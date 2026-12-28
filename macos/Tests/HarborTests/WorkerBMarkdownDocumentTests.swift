import XCTest
@testable import HarborKit

final class WorkerBMarkdownDocumentTests: XCTestCase {
    func testReadOnlyTasksKeepRawAndListDetection() throws {
        let source = "# Todo\r\n  - [ ] first | second\r\n* [x] **done**\n-   [X]\tlast\n- [x]literal\n1. [ ] ordered\n"
        let document = try XCTUnwrap(MarkdownDocument(source))
        XCTAssertEqual(document.source, source)
        XCTAssertEqual(document.blocks, [
            .heading(1,"Todo"), .task(checked:false,text:"first | second"),
            .task(checked:true,text:"**done**"), .task(checked:true,text:"last"),
            .list("- [x]literal"), .list("1. [ ] ordered")])
        XCTAssertTrue(MarkdownDocument.looksLikeMarkdown("# Todo\n- [X] task"))
    }

    func testQuotesAreContiguousAndFencesStayLiteral() throws {
        let source = "> one\n>\n>two | more\n\n> three\n~~~md\n- [x] task\n> quote\n~~~"
        XCTAssertEqual(try XCTUnwrap(MarkdownDocument(source)).blocks, [
            .quote("one\n\ntwo | more"), .quote("three"),
            .code(language:"md",source:"- [x] task\n> quote")])
    }
}
