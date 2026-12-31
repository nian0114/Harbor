import Foundation
import XCTest
@testable import HarborKit

final class MarkdownDocumentTests:XCTestCase {
    func testRemoteMarkdownPaths() {
        let path = MarkdownDocument.remotePath
        XCTAssertEqual(path("a.md","/work","user@host:~$ "),"/work/a.md")
        XCTAssertEqual(path("a.md",nil,"user@host:~$ "),"./a.md")
        XCTAssertEqual(path("../a.md",nil,"user@host:~/my repo$ "),"./my repo/../a.md")
        XCTAssertEqual(path("docs/a.md",nil,"(base) root@host:/work# "),"/work/docs/a.md")
        XCTAssertEqual(path("~/a.md","/work",""),"./a.md")
        XCTAssertNil(path("a.md",nil,"host % "))
    }
    func testStructuredDocumentPreservesRawSourceAndCodeWhitespace() throws {
        let source = "# Heading\n\n- first\n> quoted\n\n| A | B |\n| --- | :---: |\n| one | two |\n\n```swift\nlet x = 1\n  print(x)\n```\n"
        let document = try XCTUnwrap(MarkdownDocument(source))
        XCTAssertEqual(document.source,source)
        XCTAssertTrue(document.blocks.contains(.heading(1,"Heading")))
        XCTAssertTrue(document.blocks.contains(.list("- first")))
        XCTAssertTrue(document.blocks.contains(.quote("quoted")))
        XCTAssertTrue(document.blocks.contains(.table([["A","B"],["one","two"]])))
        XCTAssertTrue(document.blocks.contains(.code(language:"swift",source:"let x = 1\n  print(x)")))
    }
    func testOrdinaryCommandsDoNotMatchAndReadOnlyPathHintsHandleShellQuotes() {
        for command in ["ls","pwd","ls notes.md","echo notes.md","cat $(pwd)/a.md","cat a.md; rm a.md","cat 'unfinished.md"] {
            XCTAssertNil(MarkdownDocument.commandPath(command),command)
        }
        XCTAssertEqual(MarkdownDocument.commandPath("cat 'a folder/notes.md'"),"a folder/notes.md")
        XCTAssertEqual(MarkdownDocument.commandPath("head -n 10 a\\ folder/notes.md"),"a folder/notes.md")
        XCTAssertEqual(MarkdownDocument.commandPath("less *.md"),"*.md")
        XCTAssertEqual(MarkdownDocument.commandPath("/bin/cat -- /tmp/UPPER.MD"),"/tmp/UPPER.MD")
    }
    func testDetectionRequiresMarkdownStructureAndInputIsBounded() {
        for text in ["/Users/person","one.md\ntwo.md\nREADME.md","hello world","$ ls\nfile\n$ "] {
            XCTAssertFalse(MarkdownDocument.looksLikeMarkdown(text))
        }
        XCTAssertTrue(MarkdownDocument.looksLikeMarkdown("# Results\n- first\n- second"))
        XCTAssertTrue(MarkdownDocument.looksLikeMarkdown("```sh\nprintf 'hello'\n```"))
        XCTAssertNil(MarkdownDocument(String(repeating:"x",count:MarkdownDocument.maximumBytes+1)))
        XCTAssertNil(MarkdownDocument("before\0after"))
        XCTAssertNotNil(MarkdownDocument(String(repeating:"x",count:MarkdownDocument.maximumBytes)))
    }
}
