import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SceneTransitionRoutingTests:AppControllerTestCase {
    private func mount() -> MainWindow {
        let window=MainWindow(startServices:false);window.isReleasedWhenClosed=false
        window.alphaValue=0;window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
    private func snapshots(_ window:MainWindow) -> [NSView] {
        window.content.subviews.filter { $0 is NSImageView }
    }
    func testNewTabAndOrdinarySelectionAreImmediateWithNoOutgoingBitmap() throws {
        let window=mount();defer { window.close() }
        for index in [0,1] {
            window.select(index)
            let old=window.tabs[index],id=old.id
            window.newTabPage()
            XCTAssertTrue(window.tabs[window.selTab] is NewTab)
            XCTAssertTrue(window.tabs[index] === old);XCTAssertEqual(old.id,id)
            XCTAssertTrue(snapshots(window).isEmpty)
            XCTAssertEqual(window.tabs[window.selTab].view.layer?.opacity,1)
            XCTAssertNil(window.tabs[window.selTab].view.layer?.animation(forKey:"harbor-newtab-entry"))
            XCTAssertTrue(old.view.isHidden)
        }
    }
    func testTabSwitchKeepsMountedSurfacesOpaqueAndDoesNotReplayEntrances() throws {
        let window=mount();defer { window.close() }
        window.newTabPage()
        let page=window.tabs[window.selTab].view
        for _ in 0..<4 {
            window.select(0)
            XCTAssertTrue(page.superview === window.content);XCTAssertTrue(page.isHidden)
            XCTAssertEqual(window.vaultTab.view.layer?.opacity,1)
            XCTAssertNil(window.vaultTab.view.layer?.animation(forKey:"harbor-tab-scene"))
            window.select(2)
            XCTAssertFalse(page.isHidden);XCTAssertEqual(page.layer?.opacity,1)
            XCTAssertNil(page.layer?.animation(forKey:"harbor-newtab-entry"))
            XCTAssertTrue(window.vaultTab.view.isHidden);XCTAssertTrue(snapshots(window).isEmpty)
            let parent=page.superview
            window.select(2);XCTAssertTrue(page.superview === parent)
        }
        window.closeTab(2);XCTAssertNil(page.superview)
    }
    func testReplacingNewTabRemovesItsSurfaceWithoutAFrameCoveringTheSession() throws {
        let window=mount();defer { window.close() }
        window.newTabPage()
        let old=window.tabs[window.selTab],id=old.id
        window.openWorkspace(leaves:[TermTab(title:"fixture",view:NSView())])
        XCTAssertEqual(window.tabs[window.selTab].id,id)
        XCTAssertNil(old.view.superview);XCTAssertTrue(snapshots(window).isEmpty)
        XCTAssertFalse(window.tabs[window.selTab].view.isHidden)
        XCTAssertEqual(window.tabs[window.selTab].view.layer?.opacity,1)
    }
}
