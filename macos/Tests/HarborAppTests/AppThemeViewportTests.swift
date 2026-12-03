import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AppThemeViewportTests: XCTestCase {
    private func grid(in window: NSWindow, width: CGFloat) -> AppearanceAppThemeGrid {
        let grid = AppearanceAppThemeGrid(buttons: AppTheme.all.map(AppearanceAppThemeButton.init(skin:)))
        grid.translatesAutoresizingMaskIntoConstraints = true
        grid.frame = NSRect(x: 10, y: 10, width: width, height: 400)
        window.contentView!.addSubview(grid)
        grid.layoutSubtreeIfNeeded()
        return grid
    }
    private func assertColumns(_ expected: Int, _ grid: AppearanceAppThemeGrid,
                               file: StaticString = #filePath, line: UInt = #line) {
        let cards = grid.subviews.compactMap { $0 as? AppearanceAppThemeButton }
        let firstRow = cards.filter { abs($0.frame.minY-cards[0].frame.minY) < 0.1 }
        XCTAssertEqual(firstRow.count, expected, file: file, line: line)
        XCTAssertEqual(cards[expected].frame.minX, 0, accuracy: 0.1, file: file, line: line)
        XCTAssertEqual(cards[expected].frame.minY, cards[0].frame.height+10, accuracy: 0.1, file: file, line: line)
    }
    func testFullViewportDeterminesColumnsRegardlessOfSidebarRemainder() {
        for (viewport, inner, columns) in [(CGFloat(901),CGFloat(629),3),(900,766,2),(899,765,2),(1400,1130,3)] {
            let window = NSWindow(contentRect: NSRect(x:0,y:0,width:viewport,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            let view = grid(in:window,width:inner)
            assertColumns(columns,view)
            window.close()
        }
    }
    func testResizeReflowsEvenWhenGridWidthIsUnchangedAndObserverFollowsWindow() {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:901,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = grid(in:window,width:629)
        assertColumns(3,view)
        for width: CGFloat in [900,899,901] {
            view.needsLayout = false
            window.setContentSize(NSSize(width:width,height:900))
            NotificationCenter.default.post(name:NSWindow.didResizeNotification,object:window)
            XCTAssertTrue(view.needsLayout)
            view.layoutSubtreeIfNeeded()
            assertColumns(width <= 900 ? 2 : 3,view)
            XCTAssertEqual(view.frame.width,629)
        }
        let second = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        second.isReleasedWhenClosed = false
        defer { second.close() }
        view.removeFromSuperview(); second.contentView!.addSubview(view); view.layoutSubtreeIfNeeded()
        assertColumns(2,view)
        view.needsLayout = false
        NotificationCenter.default.post(name:NSWindow.didResizeNotification,object:window)
        XCTAssertFalse(view.needsLayout)
        NotificationCenter.default.post(name:NSWindow.didResizeNotification,object:second)
        XCTAssertTrue(view.needsLayout)
    }
}
