import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabSwitchingTests:XCTestCase {
    private final class VisibleWindow:NSWindow { override var isVisible:Bool { true } }
    private func fixture(_ body:(TabStrip,[TermTab])throws->Void) rethrows {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:1080,height:52))
        let window = VisibleWindow(contentRect:strip.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip
        let tabs = (0..<8).map { TermTab(title:$0 < 2 ? "Pinned \($0)" : "Production session \($0)",view:NSView()) }
        tabs[0].closable = false; tabs[1].closable = false
        strip.tabs = tabs; strip.selected = 2; strip.layoutSubtreeIfNeeded()
        defer { window.close(); ViewEntrance.devReduceMotion = reduced }
        try body(strip,tabs)
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testSixTabsReuseMeasurementsAndCellsAcrossRapidSwitches() {
        fixture { strip,tabs in
            for selected in 2..<8 { strip.selected = selected; strip.layoutSubtreeIfNeeded() }
            let measurements = strip.titleMeasurementCount, configurations = strip.cellConfigurationCount
            let cells = all(strip).compactMap { $0 as? TabCell }
            for index in 0..<120 {
                strip.selected = 2+index%6; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
            }
            XCTAssertEqual(strip.titleMeasurementCount,measurements)
            XCTAssertEqual(strip.cellConfigurationCount-configurations,240,"Only the previous and incoming selection change")
            for cell in cells { XCTAssertTrue(all(strip).contains { $0 === cell }) }
            XCTAssertEqual(strip.tabs.map(\.id),tabs.map(\.id))
            XCTAssertEqual(strip.selected,7)
        }
    }
    func testUnchangedMetadataLeavesTheCurrentAnimationAndControlsAlone() {
        fixture { strip,_ in
            strip.displayMode = .always; strip.selected = 4; strip.layoutSubtreeIfNeeded()
            let animations = strip.frameAnimationCount, configurations = strip.cellConfigurationCount
            let measurements = strip.titleMeasurementCount
            XCTAssertGreaterThan(animations,0)
            for _ in 0..<30 { strip.reloadMetadata(); strip.layoutSubtreeIfNeeded() }
            XCTAssertEqual(strip.frameAnimationCount,animations)
            XCTAssertEqual(strip.cellConfigurationCount,configurations)
            XCTAssertEqual(strip.titleMeasurementCount,measurements)
        }
    }
    func testRenamingAndReplacingAModelStillInvalidateItsCachedPresentation() throws {
        try fixture { strip,tabs in
            strip.selected = 3; strip.layoutSubtreeIfNeeded()
            let measurements = strip.titleMeasurementCount
            let cell = try XCTUnwrap(all(strip).first { $0.accessibilityIdentifier() == "tab-"+tabs[3].id.uuidString })
            _ = tabs[3].rename("A substantially longer renamed session")
            strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(strip.titleMeasurementCount,measurements)
            XCTAssertEqual(cell.accessibilityLabel(),tabs[3].title)
            let replacement = TermTab(title:tabs[3].title,view:NSView())
            replacement.adoptEmptyTabIdentity(tabs[3].id); replacement.iconName = "cols"
            var updated = tabs; updated[3] = replacement
            let configurations = strip.cellConfigurationCount
            strip.tabs = updated; strip.layoutSubtreeIfNeeded()
            XCTAssertEqual(strip.cellConfigurationCount,configurations+1)
            XCTAssertTrue(all(strip).contains { $0 === cell })
            XCTAssertTrue(strip.tabs[3] === replacement)
        }
    }
    func testReturningToATabReusesItsActionsWithoutKeepingInactiveActionsMounted() throws {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)), sftp = SFTPTab()
        strip.tabs = [sftp,TermTab(title:"Other",view:NSView())]
        strip.selected = 0; strip.layoutSubtreeIfNeeded()
        let action = try XCTUnwrap(all(strip).first { $0.accessibilityIdentifier() == "tab-sftp-reset-"+sftp.id.uuidString })
        for _ in 0..<12 {
            strip.selected = 1; strip.layoutSubtreeIfNeeded()
            XCTAssertFalse(all(strip).contains { $0 === action })
            XCTAssertFalse((action as? NSControl)?.isEnabled ?? true)
            strip.selected = 0; strip.layoutSubtreeIfNeeded()
            XCTAssertTrue(all(strip).contains { $0 === action })
        }
    }
    private final class Surface:NSView {
        var forcedDisplays = 0, sizes = 0
        override func displayIfNeeded() { forcedDisplays += 1; super.displayIfNeeded() }
        override func setFrameSize(_ newSize:NSSize) { sizes += 1;super.setFrameSize(newSize) }
    }
    func testSixRetainedSurfacesSwitchWithoutSynchronousDrawingOrRepeatedResizing() {
        let host = NSView(frame:NSRect(x:0,y:0,width:1000,height:700))
        let pages = (0..<6).map { _ in Surface() }
        var previous:Surface?
        for index in 0..<120 {
            let page = pages[index%6]
            TabSurfacePresentation.show(page,previous:previous,in:host,retaining:pages)
            XCTAssertFalse(page.isHidden); XCTAssertEqual(page.layer?.opacity ?? 1,1)
            previous = page
        }
        XCTAssertEqual(host.subviews.count,6)
        XCTAssertEqual(pages.reduce(0) { $0+$1.forcedDisplays },0)
        XCTAssertEqual(pages.reduce(0) { $0+$1.sizes },6)
        XCTAssertEqual(pages.filter { !$0.isHidden }.count,1)
    }
}
