import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class VaultMenuNavigationTests: AppControllerTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,NSView)throws->Void) throws {
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil)
        defer { VMenu.close();window.close();ViewEntrance.devReduceMotion=reduce }
        try body(window,try XCTUnwrap(window.contentView))
    }
    private func navigate(_ name:String,in root:NSView,window:MainWindow,keyboard:Bool) throws {
        let index=try XCTUnwrap(kSections.firstIndex { $0.id==name })
        let item=try XCTUnwrap(all(root).compactMap { $0 as? SideItem }.first { $0.index==index })
        if keyboard {
            XCTAssertTrue(window.makeFirstResponder(item))
            item.keyDown(with:try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:1,
                windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)))
        } else { XCTAssertTrue(item.accessibilityPerformPress()) }
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.vaultTab.currentSection,index)
    }
    func testPublicSidebarNavigationClosesOldMenusAndRejectsTheirActions() throws {
        for keyboard in [false,true] {
            for (section,identifier) in [("keychain","kc-menu"),("fwd","fwd-menu"),("snippets","snip-menu"),("knownhosts","known-more")] {
                try fixture { window,root in
                    window.showSectionByName(section);root.layoutSubtreeIfNeeded()
                    let trigger=try XCTUnwrap(all(root).first { $0.accessibilityIdentifier()==identifier } as? NSButton)
                    trigger.performClick(nil);root.layoutSubtreeIfNeeded()
                    XCTAssertTrue(VMenu.isOpen(in:window),identifier)
                    let stale=try XCTUnwrap(all(root).compactMap { $0 as? VMenuItem }.first)
                    var calls=0;stale.fire={ calls += 1 }
                    try navigate("hosts",in:root,window:window,keyboard:keyboard)
                    XCTAssertFalse(VMenu.isOpen(in:window),"\(identifier)/keyboard=\(keyboard)")
                    XCTAssertNil(stale.window)
                    XCTAssertFalse(stale.accessibilityPerformPress())
                    stale.performClick(nil)
                    XCTAssertEqual(calls,0,"A detached page must not retain an actionable menu")
                }
            }
        }
    }
    func testNavigationDoesNotDismissAnotherWindowsMenuOrUnrelatedOverlay() throws {
        try fixture { window,root in
            let other=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
            other.isReleasedWhenClosed=false;defer { other.close() }
            let anchor=NSView(frame:NSRect(x:20,y:200,width:20,height:20));other.contentView!.addSubview(anchor)
            VMenu.show(anchor:anchor,entries:[VMenuEntry("Fixture")])
            let marker=NSView(frame:NSRect(x:0,y:0,width:10,height:10))
            WindowOverlay.attach(marker,to:root,order:.notification)
            try navigate("keychain",in:root,window:window,keyboard:false)
            XCTAssertTrue(VMenu.isOpen(in:other));XCTAssertTrue(marker.window === window)
        }
    }

    func testNavigationClosesOnlyTheNavigatingWindowsPalette() throws {
        try fixture { window, root in
            let other = MainWindow(); other.isReleasedWhenClosed = false
            other.setContentSize(NSSize(width: 1400, height: 900))
            defer { Palette.close(in: other); other.close() }
            let otherRoot = try XCTUnwrap(other.contentView)
            Palette.open(in: other)
            let palette = try XCTUnwrap(otherRoot.subviews.first { $0 is Palette })
            Palette.devType("unchanged query")

            // AX and keyboard navigation must not dismiss another owner.
            try navigate("keychain", in: root, window: window, keyboard: false)
            try navigate("hosts", in: root, window: window, keyboard: true)
            XCTAssertTrue(Palette.isOpen(in: other))
            XCTAssertTrue(palette.superview === otherRoot)
            let input = try XCTUnwrap(all(palette).compactMap { $0 as? NSTextField }
                .first { $0.stringValue == "unchanged query" })
            XCTAssertEqual(input.stringValue, "unchanged query")

            // The same public route still closes its own palette.
            try navigate("keychain", in: otherRoot, window: other, keyboard: false)
            XCTAssertFalse(Palette.isOpen(in: other))
            XCTAssertNil(palette.superview)
        }
    }
}
