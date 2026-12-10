import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PanelContentBoxTests:AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testPublicLoginAndAppearancePanelsKeepBorderInsideTheirPaddingAtEveryWidth() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { ViewEntrance.devReduceMotion=reduced }
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil);defer { window.close() }
        for section in ["account","appearance"] {
            window.showSectionByName(section)
            let root=try XCTUnwrap(window.contentView)
            let panels=all(root).compactMap { $0 as? VPanel };XCTAssertFalse(panels.isEmpty)
            let entries=all(root).compactMap { $0 as? NSTextField }.filter { $0.accessibilityIdentifier()=="account-email" }
            entries.first?.stringValue="panel-draft@example.invalid"
            if let entry=entries.first { XCTAssertTrue(window.makeFirstResponder(entry)) }
            for width:CGFloat in [1400,640,1400] {
                window.setContentSize(NSSize(width:width,height:900))
                for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
                XCTAssertEqual(root.bounds.size,NSSize(width:width,height:900))
                for panel in panels where !panel.isHiddenOrHasHiddenAncestor {
                    let visible=panel.arrangedSubviews.filter { !($0.isHidden || panel.visibilityPriority(for:$0) == .notVisible) }
                    let first=try XCTUnwrap(visible.first),last=try XCTUnwrap(visible.last)
                    let firstRect=first.frame,lastRect=last.frame
                    let top = firstRect.minY, bottom = panel.bounds.maxY-lastRect.maxY
                    XCTAssertEqual(panel.edgeInsets.top,19)
                    XCTAssertEqual(panel.edgeInsets.bottom,19)
                    XCTAssertEqual(top+bottom,38,accuracy:1)
                    XCTAssertEqual(top,19,accuracy:1)
                    XCTAssertEqual(bottom,19,accuracy:1)
                    for child in visible {
                        let rect=child.alignmentRect(forFrame:child.frame)
                        XCTAssertEqual(rect.minX,19,accuracy:0.01)
                        XCTAssertEqual(panel.bounds.maxX-rect.maxX,19,accuracy:0.01)
                    }
                }
                if let entry=entries.first {
                    XCTAssertEqual(entry.stringValue,"panel-draft@example.invalid")
                    XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === entry)
                    XCTAssertTrue(all(root).contains { $0 === entry })
                }
            }
        }
    }
}
