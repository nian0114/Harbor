import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ToastLineBreakTests: AppControllerTestCase {
    private func field(_ id: String, in card: SftpToast) throws -> NotificationTextLabel {
        try XCTUnwrap(card.subviews.compactMap { $0 as? NotificationTextLabel }.first { $0.accessibilityIdentifier()==id })
    }
    private func size(_ card: SftpToast, width: CGFloat = 340) {
        card.frame.size=NSSize(width:width,height:card.cardHeight(width:width))
        card.needsLayout=true;card.layoutSubtreeIfNeeded()
    }
    private func lines(_ label: NotificationTextLabel) -> [String] {
        let layout=label.textLayout(width:label.bounds.width)
        return layout.lines.map { (layout.text as NSString).substring(with:NSRange(location:$0.range.location,length:$0.range.length)).trimmingCharacters(in:.whitespacesAndNewlines) }
    }
    func testWarningBodyCanUseVisibleHyphenBreaksWithoutChangingTheOriginalText() throws {
        let source="\u{672a}\u{8bc6}\u{522b}\u{5230}\u{6709}\u{6548}\u{6761}\u{76ee}\u{ff1a}A90B66F0-4758-49F7-A858-0D4F735863F6.json\n\u{6709} 1 \u{6761}\u{5bfc}\u{5165}\u{8b66}\u{544a}"
        let card=SftpToast(text:source,title:"Harbor",reduceMotion:{true})
        size(card)
        let field=try field("toast-body",in:card)
        XCTAssertEqual(lines(field),["\u{672a}\u{8bc6}\u{522b}\u{5230}\u{6709}\u{6548}\u{6761}\u{76ee}\u{ff1a}A90B66F0-","4758-49F7-A858-","0D4F735863F6.json \u{6709} 1 \u{6761}\u{5bfc}\u{5165}\u{8b66}","\u{544a}"])
        XCTAssertEqual(field.stringValue,source)
        XCTAssertEqual(field.frame.width,192.90625)
    }
    func testFilenameTitleFillsTheRemainingLineBeforeWrappingAtAHyphen() throws {
        let source="Export A90B66F0-4758-49F7-A858-0D4F735863F6.json"
        let card=SftpToast(text:"File could not be written.",title:source,reduceMotion:{true})
        size(card)
        let field=try field("toast-title",in:card)
        XCTAssertEqual(lines(field),["Export A90B66F0-4758-","49F7-A858-","0D4F735863F6.json"])
        XCTAssertEqual(field.stringValue,source)
        XCTAssertEqual(field.frame.width,192.90625)
    }
    func testOrdinaryHyphensRetainTheirExistingBreaksAndWidthsReflowBackToTheSameLines() throws {
        let source="Import result: release-build-for-macos-aarch64.json could not be processed."
        let card=SftpToast(text:source,title:"Import result",reduceMotion:{true})
        size(card)
        let label=try field("toast-body",in:card),expected=["Import result: release-build-for-","macos-aarch64.json could not be","processed."]
        XCTAssertEqual(lines(label),expected)
        size(card,width:280);XCTAssertGreaterThan(lines(label).count,expected.count)
        size(card);XCTAssertEqual(lines(label),expected)
        XCTAssertEqual(label.stringValue,source)
    }
}
