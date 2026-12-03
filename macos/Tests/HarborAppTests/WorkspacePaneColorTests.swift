import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspacePaneColorTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func check(_ color:NSColor?, _ expected:UInt32, file:StaticString = #filePath, line:UInt = #line) throws {
        let actual = try XCTUnwrap(color?.usingColorSpace(.sRGB),file:file,line:line), value = Theme.RGBA(expected)
        XCTAssertEqual(actual.redComponent,value.r,accuracy:1/255,file:file,line:line)
        XCTAssertEqual(actual.greenComponent,value.g,accuracy:1/255,file:file,line:line)
        XCTAssertEqual(actual.blueComponent,value.b,accuracy:1/255,file:file,line:line)
    }
    func testFocusedBorderAndUnfocusedHeadingResolveTheirSeparateRoles() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; Theme.reapply()
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let a = IdleLeaf(title:"first",view:NSView()), b = IdleLeaf(title:"second",view:NSView()), ws = Workspace(seed:a)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = ws.view
        defer { ws.killAll(); window.close() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right)); ws.applyChrome(TermTheme.for("harbor")); ws.layoutNow()
        ws.focus(try XCTUnwrap(ws.model.leaf(a.wsLeafId)),grab:false)
        let first = try XCTUnwrap(a.view.superview as? WorkspacePaneView), second = try XCTUnwrap(b.view.superview as? WorkspacePaneView)
        try check(first.layer?.borderColor.flatMap(NSColor.init(cgColor:)),0x17617d)
        try check(second.layer?.borderColor.flatMap(NSColor.init(cgColor:)),0x283946)
        let heading = try XCTUnwrap(all(second).compactMap { $0 as? NSTextField }.first { $0.stringValue == b.wsHeadTitle })
        try check(heading.textColor,0x6c8290)
        for button in second.actionGroup?.arrangedSubviews.compactMap({ $0 as? WorkspacePaneAction }) ?? [] {
            XCTAssertEqual(button.inheritedForeground,TermTheme.for("harbor").muted)
        }
        XCTAssertNil(a.session); XCTAssertNil(b.session); XCTAssertFalse(window.isVisible)
    }
    func testRetainedFocusBorderFollowsAllSixApplicationAccentColors() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let a = IdleLeaf(title:"first",view:NSView()), b = IdleLeaf(title:"second",view:NSView()), ws = Workspace(seed:a)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = ws.view
        defer { ws.killAll(); window.close() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right)); ws.applyChrome(TermTheme.for("harbor")); ws.layoutNow()
        ws.focus(try XCTUnwrap(ws.model.leaf(a.wsLeafId)),grab:false)
        let pane = try XCTUnwrap(a.view.superview as? WorkspacePaneView), frame = pane.frame
        // Rounded 8-bit colors from Chrome's computed color-mix results.
        for (skin,expected) in [("harbor-light",UInt32(0x17617d)),("nordic-mist",0x2653ac),("warm-sand",0x8b5237),("midnight-slate",0x346cb9),("graphite-pro",0x525cb9),("forest-night",0x22886a)] {
            Theme.appThemeID = skin; Theme.mode = AppTheme.for(skin).isDark ? .dark : .light; Theme.reapply()
            try check(pane.layer?.borderColor.flatMap(NSColor.init(cgColor:)),expected)
            XCTAssertEqual(pane.frame,frame)
        }
    }
    func testBroadcastExcludedAndSingleStatesRestoreEveryVisualRole() throws {
        let pane = WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200)), theme = TermTheme.for("harbor")
        pane.layer?.borderWidth = 1.5; pane.layer?.cornerRadius = 8
        let heading = NSTextField(labelWithString:"fixture"), icon = NSImageView(), button = WorkspacePaneAction(icon:"eye",target:nil,action:#selector(NSObject.description))
        let group = NSStackView(views:[button]); pane.addSubview(heading); pane.addSubview(icon); pane.addSubview(group)
        pane.titleLabel = heading; pane.titleIcon = icon; pane.actionGroup = group
        pane.configureAppearance(theme:theme,focused:true,membership:.target,single:false); pane.layoutSubtreeIfNeeded()
        try check(pane.layer?.borderColor.flatMap(NSColor.init(cgColor:)),0x51a188)
        try check(heading.textColor,0x5ec49e); XCTAssertEqual(button.inheritedForeground,theme.cursor)
        XCTAssertTrue(pane.isBroadcastTarget); XCTAssertEqual(pane.alphaValue,1)
        let inner = try XCTUnwrap(pane.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.opacity == 1 })
        XCTAssertEqual(try XCTUnwrap(NSColor(cgColor:XCTUnwrap(inner.strokeColor))).alphaComponent,0.18,accuracy:0.0001)
        pane.configureAppearance(theme:theme,focused:true,membership:.excluded,single:false)
        try check(pane.layer?.borderColor.flatMap(NSColor.init(cgColor:)),0x283946)
        try check(heading.textColor,0x9ab0be); XCTAssertEqual(pane.alphaValue,0.88)
        pane.configureAppearance(theme:theme,focused:false,membership:.excluded,single:false)
        try check(heading.textColor,0x6c8290); XCTAssertEqual(button.inheritedForeground,theme.muted)
        pane.configureAppearance(theme:theme,focused:true,membership:.target,single:true)
        XCTAssertFalse(pane.isBroadcastTarget); XCTAssertEqual(pane.alphaValue,1)
        XCTAssertEqual(try XCTUnwrap(NSColor(cgColor:XCTUnwrap(pane.layer?.borderColor))).alphaComponent,0)
        XCTAssertEqual(try XCTUnwrap(NSColor(cgColor:XCTUnwrap(inner.strokeColor))).alphaComponent,0)
    }

}
