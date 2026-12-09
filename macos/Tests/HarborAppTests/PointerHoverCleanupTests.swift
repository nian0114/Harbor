import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class PointerHoverCleanupTests: XCTestCase {
    private final class Window: NSWindow { override var isVisible: Bool { true } }
    private final class Mouse: NSEvent {
        weak var host: NSWindow?
        let point: NSPoint
        init(_ view: NSView, window: NSWindow? = nil) {
            host = window ?? view.window
            point = view.convert(NSPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil)
            super.init()
        }
        required init?(coder: NSCoder) { nil }
        override var type: NSEvent.EventType { .mouseEntered }
        override var window: NSWindow? { host }
        override var locationInWindow: NSPoint { point }
    }
    private var oldTheme: String?, oldMode = Theme.mode
    private var oldReduced = ViewEntrance.devReduceMotion
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        oldTheme = Theme.appThemeID; oldMode = Theme.mode; oldReduced = ViewEntrance.devReduceMotion
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = true
        TactileFeedback.install(); TactileFeedback.finishAll()
    }
    override func tearDown() {
        TactileFeedback.finishAll()
        Theme.appThemeID = oldTheme; Theme.mode = oldMode; ViewEntrance.devReduceMotion = oldReduced; Theme.reapply()
        super.tearDown()
    }
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func window(_ content: NSView) -> NSWindow {
        let host = Window(contentRect:NSRect(x:0,y:0,width:1400,height:850),styleMask:.borderless,backing:.buffered,defer:false)
        host.isReleasedWhenClosed = false; host.alphaValue = 0
        content.frame = host.contentView!.bounds; host.contentView = content; content.layoutSubtreeIfNeeded()
        return host
    }
    private func page(_ body: (NewTabPage, [NSButton], NSWindow) throws -> Void) throws {
        var ids: [String] = []
        defer { ids.forEach { _ = hb_vault_delete(Vault.shared.vault,$0) } }
        for name in ["Hover A","Hover B","Hover C"] {
            let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
            hb_obj_set_str(object,"name",name); hb_obj_set_str(object,"proto","local")
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
            ids.append(String(cString:hb_obj_id(object)))
        }
        let page = NewTabPage(), host = window(page)
        defer { TactileFeedback.finishAll(); host.close() }
        let rows = try ids.map { id in
            try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first {
                $0.accessibilityIdentifier() == "new-tab-recent-" + id
            })
        }
        try body(page,rows,host)
    }
    private func checkRow(_ row: NSView, hovered: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let canvas = try XCTUnwrap(UICaptureBitmap(width:Int(row.bounds.width),height:Int(row.bounds.height)),file:file,line:line)
        canvas.paint(row,in:row.bounds)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(canvas.png)),file:file,line:line)
        var pixel = [Int](repeating:0,count:4)
        bitmap.getPixel(&pixel,atX:250,y:8)
        let expected = Theme.c(hovered ? "rowHover" : "card")
        XCTAssertEqual(Double(pixel[0]),expected.r*255,accuracy:2,file:file,line:line)
        XCTAssertEqual(Double(pixel[1]),expected.g*255,accuracy:2,file:file,line:line)
        XCTAssertEqual(Double(pixel[2]),expected.b*255,accuracy:2,file:file,line:line)
    }
    func testRecentRowsHaveOneHoverOwnerWhenExitEventsAreMissingAcrossEverySkin() throws {
        try page { page,rows,_ in
            var actions = 0; page.onConnect = { _ in actions += 1 }
            for skin in AppTheme.all {
                TactileFeedback.finishAll(); Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
                for (index,row) in rows.enumerated() {
                    row.mouseEntered(with:Mouse(row)) // deliberately omit every mouseExited
                    for (other,candidate) in rows.enumerated() { try checkRow(candidate,hovered:other == index) }
                }
            }
            XCTAssertEqual(actions,0)
            rows[0].performClick(nil); XCTAssertEqual(actions,1)
        }
    }
    func testGlobalFeedbackExitAlsoClearsTheDrawnRecentRow() throws {
        try page { _,rows,_ in
            let row = rows[0], feedback = try XCTUnwrap(TactileFeedback.forView(rows[0]))
            row.mouseEntered(with:Mouse(row)); feedback.update(hovered:true,pressed:false)
            try checkRow(row,hovered:true)
            feedback.update(hovered:false,pressed:false)
            try checkRow(row,hovered:false)
        }
    }
    func testRecentRowHideDetachAndDisableClearHoverBeforeReturning() throws {
        try page { _,rows,_ in
            let row = rows[0], parent = try XCTUnwrap(row.superview)
            for state in ["hidden","ancestor","detached","disabled"] {
                row.mouseEntered(with:Mouse(row)); try checkRow(row,hovered:true)
                switch state {
                case "hidden": row.isHidden = true; row.isHidden = false
                case "ancestor": parent.isHidden = true; parent.isHidden = false
                case "detached": row.removeFromSuperview(); parent.addSubview(row)
                default: row.isEnabled = false; row.isEnabled = true
                }
                try checkRow(row,hovered:false)
                XCTAssertFalse(try XCTUnwrap(TactileFeedback.forView(row)).hovered,state)
            }
        }
    }
    func testWindowAndApplicationDeactivationClearHoverAndAllowReentry() throws {
        try page { _,rows,host in
            for name in [NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.willCloseNotification,NSApplication.didResignActiveNotification] {
                rows[0].mouseEntered(with:Mouse(rows[0])); try checkRow(rows[0],hovered:true)
                NotificationCenter.default.post(name:name,object:name == NSApplication.didResignActiveNotification ? NSApp : host)
                try checkRow(rows[0],hovered:false)
                rows[0].mouseEntered(with:Mouse(rows[0])); try checkRow(rows[0],hovered:true)
                rows[0].mouseExited(with:Mouse(rows[0]))
            }
        }
    }
    func testQuickCardCleanupRemovesItsShadowAndLift() throws {
        try page { page,_,host in
            let card = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "new-tab-local" })
            card.mouseEntered(with:Mouse(card))
            XCTAssertGreaterThan(NSColor(cgColor:try XCTUnwrap(card.layer?.shadowColor))?.alphaComponent ?? 0,0)
            NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:host)
            XCTAssertEqual(NSColor(cgColor:try XCTUnwrap(card.layer?.shadowColor))?.alphaComponent,0)
            XCTAssertNil(card.layer?.animation(forKey:"harbor-newtab-shadow"))
            XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(card.layer).transform))
        }
    }
    private func strip(_ body: (TabStrip, [TabCell], NSWindow) throws -> Void) throws {
        let strip = TabStrip(), host = window(strip)
        defer { TactileFeedback.finishAll(); host.close() }
        let tabs = ["Selected","Hover A","Hover B"].map { TermTab(title:$0,view:NSView()) }
        strip.tabs = tabs; strip.selected = 0; strip.displayMode = .never; strip.layoutSubtreeIfNeeded()
        let cells = try tabs.map { tab in try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first {
            $0.accessibilityIdentifier() == "tab-" + tab.id.uuidString
        }) }
        try body(strip,cells,host)
    }
    func testTabHandoffAndLifecycleCleanupPreserveSelectionAndKeyboardFocus() throws {
        try strip { strip,cells,host in
            let selectedColor = cells[0].displayedColors[0]
            cells[1].mouseEntered(with:Mouse(cells[1])); XCTAssertGreaterThan(cells[1].displayedColors[0].alphaComponent,0)
            cells[2].mouseEntered(with:Mouse(cells[2]))
            XCTAssertEqual(cells[1].displayedColors[0].alphaComponent,0)
            for state in ["hidden","detached","disabled","resigned"] {
                let cell = cells[2], parent = try XCTUnwrap(cell.superview)
                cell.mouseEntered(with:Mouse(cell)); cell.closeHovered = true
                switch state {
                case "hidden": cell.isHidden = true; cell.isHidden = false
                case "detached": cell.removeFromSuperview(); parent.addSubview(cell)
                case "disabled": cell.isEnabled = false; cell.isEnabled = true
                default: NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:host)
                }
                XCTAssertEqual(cell.displayedColors[0].alphaComponent,0,state)
                XCTAssertFalse(cell.closeHovered,state)
                XCTAssertEqual(strip.selected,0); XCTAssertEqual(cells[0].displayedColors[0],selectedColor)
            }
            XCTAssertTrue(host.makeFirstResponder(cells[2]))
            cells[2].mouseEntered(with:Mouse(cells[2]))
            TactileFeedback.forView(cells[2])?.update(hovered:false,pressed:false)
            XCTAssertEqual(cells[2].displayedColors[0].alphaComponent,0)
            XCTAssertTrue(host.firstResponder === cells[2]); XCTAssertTrue(cells[2].actionsVisible)
        }
    }
    func testAnEnterFromTheOldWindowCannotRehighlightADetachedCard() throws {
        try page { _,rows,host in
            let row = rows[0], event = Mouse(row,window:host)
            row.mouseEntered(with:event)
            row.removeFromSuperview(); row.mouseEntered(with:event)
            try checkRow(row,hovered:false)
        }
    }
    func testMovingIntoATabActionKeepsTheParentHoverUntilThePointerLeaves() throws {
        let strip = TabStrip(), host = window(strip), sftp = SFTPTab()
        defer { TactileFeedback.finishAll(); sftp.kill(); host.close() }
        strip.tabs = [sftp,TermTab(title:"Other",view:NSView())]; strip.selected = 0
        strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first {
            $0.accessibilityIdentifier() == "tab-" + sftp.id.uuidString
        })
        cell.mouseEntered(with:Mouse(cell)); strip.layoutSubtreeIfNeeded()
        let action = try XCTUnwrap(all(cell).first { $0.accessibilityIdentifier() == "tab-sftp-reset-" + sftp.id.uuidString })
        XCTAssertTrue(cell.actionsVisible)
        TactileFeedback.pointerEntered(action)
        XCTAssertTrue(cell.actionsVisible)
        XCTAssertFalse(action.isHidden)
        TactileFeedback.pointerExited(action)
        XCTAssertFalse(cell.actionsVisible)
        cell.mouseEntered(with:Mouse(cell)); TactileFeedback.pointerEntered(action)
        action.removeFromSuperview(); TactileFeedback.forView(action)?.finish()
        XCTAssertFalse(cell.actionsVisible,"Removing a hovered child must clear its former parent too")
    }
}
