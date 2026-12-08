import XCTest
@testable import HarborKit

final class TerminalLinkTests:XCTestCase {
    func testOnlyExplicitWebAndMailLinksCanOpen() {
        for uri in ["https://example.com/path?q=1","http://localhost:8000/","mailto:user@example.com"] {
            XCTAssertNotNil(TerminalLink.url(uri))
        }
        for uri in ["file:///Applications/Terminal.app","javascript:alert(1)","ssh://root@example.com","https://", "https://example.com/\nattack", " https://example.com/"] {
            XCTAssertNil(TerminalLink.url(uri))
        }
    }
}
