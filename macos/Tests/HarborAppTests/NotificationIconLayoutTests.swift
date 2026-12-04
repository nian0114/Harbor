import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationIconLayoutTests: AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testEveryKindStaysExactlyCenteredAcrossFractionalRowOriginsAndPanelWidths() throws {
        let center=NotifyCenter(system:NoopSystemNotifier())
        for kind in ["ok","err","info"] { center.post(kind:kind,title:kind+" notice",body:"Message body",targetID:nil) }
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        let panel=NotifyPanel(center:center);window.contentView!.addSubview(panel)
        for width:CGFloat in [380,260,380] {
            panel.frame.size=panel.fittedSize(width:width,maximumHeight:480)
            panel.layoutSubtreeIfNeeded()
            let rows=all(panel).compactMap { $0 as? NotifRow };XCTAssertEqual(rows.count,3)
            for row in rows {
                let tile=try XCTUnwrap(all(row).compactMap { $0 as? NotificationIconTile }.first)
                XCTAssertEqual(tile.bounds.size,NSSize(width:30,height:30))
                XCTAssertEqual(tile.layer?.cornerRadius,8)
                XCTAssertEqual(tile.iconRect,NSRect(x:7.5,y:7.5,width:15,height:15),"Do not round the center according to each row's fractional global origin")
                XCTAssertEqual(tile.iconRect.midX,tile.bounds.midX)
                XCTAssertEqual(tile.iconRect.midY,tile.bounds.midY)
            }
        }
    }
}
