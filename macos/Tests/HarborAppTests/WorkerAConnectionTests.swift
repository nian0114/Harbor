import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerAConnectionTests: XCTestCase {
    func testUnresolvedHostProgressFollowsAllSkinsAcrossFailureAndCompletion() throws {
        let mode = Theme.mode, theme = Theme.appThemeID
        defer { Theme.mode = mode; Theme.appThemeID = theme; Theme.reapply() }
        let tab = SSHTab(hostId:"missing-worker-a-host",quickTarget:nil,window:nil,title:"Unknown")
        defer { tab.kill() }
        func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let progress = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionProgress }.first)
        for skin in AppTheme.all {
            progress.advance(to:1)
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(progress.bars[0].layer?.backgroundColor,skin.color("trackBg").color.cgColor,skin.id)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,skin.color("trackBg").color.cgColor,skin.id)
            progress.advance(to:4)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,Theme.blue.color.cgColor)
            progress.stop()
            XCTAssertEqual(progress.nodes[0].layer?.backgroundColor,Theme.red.color.cgColor)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,skin.color("trackBg").color.cgColor)
        }
    }
}
