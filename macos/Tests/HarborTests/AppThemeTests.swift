import XCTest
@testable import HarborKit

final class AppThemeTests:XCTestCase {
    func testSixIndependentSkinPalettesHaveAuthoritativeChromeAndAccentValues() {
        XCTAssertEqual(AppTheme.all.count,6);XCTAssertEqual(AppTheme.all.filter(\.isDark).count,3)
        let values:[(String,UInt32,UInt32,UInt32)]=[("harbor-light",0x18272f,0xeff4f5,0x0d7a9e),("nordic-mist",0xe3eaf2,0xf3f6fa,0x2563eb),("warm-sand",0x2a231f,0xf3ede4,0xc8622e),("midnight-slate",0x0c1220,0x131a2b,0x3b8bff),("graphite-pro",0x111216,0x17191e,0x6b72ff),("forest-night",0x0b1411,0x111d18,0x1eb880)]
        for (id,bar,content,accent) in values {
            let skin=AppTheme.for(id)
            XCTAssertEqual(skin.color("titlebar"),.init(bar));XCTAssertEqual(skin.color("content"),.init(content));XCTAssertEqual(skin.color("blue"),.init(accent))
            for role in AppTheme.roles.keys { XCTAssertNotEqual(skin.color(role),.init(0xff00ff),"Missing \(id).\(role)") }
        }
        XCTAssertEqual(AppTheme.for("future-skin").id,"harbor-light")
    }
    func testWorkCanvasRolesAcrossAllSixSkins() {
        let mode = Theme.mode, id = Theme.appThemeID
        defer { Theme.mode = mode; Theme.appThemeID = id }
        let palette: [(String, Theme.RGBA, Theme.RGBA)] = [
            ("workAmber", .init(0xc27610), .init(0xf3b55a)),
            ("workAmberSoft", .init(0xd98a2b, 0.12), .init(0xf3b55a, 0.16)),
            ("workAmberBorder", .init(0xd98a2b, 0.34), .init(0xf3b55a, 0.38)),
            ("workViolet", .init(0x6c52d3), .init(0xa996ff)),
            ("workVioletSoft", .init(0x6c52d3, 0.11), .init(0xa996ff, 0.16)),
            ("workVioletBorder", .init(0x6c52d3, 0.30), .init(0xa996ff, 0.36)),
            ("workCobalt", .init(0x2b6de0), .init(0x78aefb)),
            ("workReturn0", .init(0xc8770e), .init(0xf3b254)),
            ("workReturn1", .init(0x7c4dcc), .init(0xba96ff)),
            ("workReturn2", .init(0xc93e72), .init(0xf27aa6)),
            ("workReturn3", .init(0x28855b), .init(0x6cd69e)),
            ("workReturn4", .init(0x2d68c4), .init(0x7ab4ff)),
        ]
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id
            Theme.mode = skin.isDark ? .dark : .light
            let values = [Theme.workAmber, Theme.workAmberSoft, Theme.workAmberBorder,
                          Theme.workViolet, Theme.workVioletSoft, Theme.workVioletBorder, Theme.workCobalt,
                          Theme.workReturn0, Theme.workReturn1, Theme.workReturn2, Theme.workReturn3, Theme.workReturn4]
            for (i, entry) in palette.enumerated() {
                let (role, light, dark) = entry
                let expected = skin.isDark ? dark : light
                XCTAssertEqual(skin.color(role), expected, "\(skin.id).\(role)")
                XCTAssertEqual(values[i], expected, "\(skin.id).\(role)")
            }
        }
    }
    func testSystemPairsAndGlobalTokensDoNotChangeTheTerminalPalette() {
        let mode=Theme.mode,id=Theme.appThemeID
        defer { Theme.mode=mode;Theme.appThemeID=id }
        let terminal=TermTheme.for("nord")
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id
            for dark in [false,true] {
                Theme.mode=dark ? .dark : .light
                XCTAssertEqual(Theme.resolvedAppTheme?.id,skin.variant(dark:dark).id)
                XCTAssertEqual(Theme.isDark,dark)
                XCTAssertEqual(Theme.content,skin.variant(dark:dark).color("content"))
                XCTAssertEqual(TermTheme.for("nord").bg,terminal.bg)
            }
        }
    }
    func testEveryTerminalPalettePreservesExplicitRGBAndIndexedOutput() {
        XCTAssertEqual(Set(TermTheme.all.map(\.id)),Set(["harbor","nord","catppuccin","gruvbox","everforest","solarized","paper-warm","light"]))
        for theme in TermTheme.all {
            XCTAssertEqual(theme.ansi.count,16)
            XCTAssertEqual(theme.color(3,idx:0,r:0x12,g:0x34,b:0x56,def:theme.fg),.init(0x123456))
            XCTAssertEqual(theme.color(2,idx:200,r:0,g:0,b:0,def:theme.fg),Theme.palette256[200])
            XCTAssertNotEqual(theme.fg,theme.cursor)
        }
        XCTAssertEqual(TermTheme.for("harbor").bg,.init(0x162028));XCTAssertEqual(TermTheme.for("harbor").fg,.init(0xcad6de))
        XCTAssertEqual(TermTheme.for("paper-warm").bg,.init(0xfdf6e3));XCTAssertEqual(TermTheme.for("light").fg,.init(0x334155))
        XCTAssertEqual(TermTheme.for("ubuntu").id,"ubuntu")
    }
}
