import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class LanguageSettingsTests: XCTestCase {
    private var savedSettings: OpaquePointer?

    override func setUpWithError() throws {
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &savedSettings), HB_OK)
        Vault.shared.setSetting("language", "system")
        Lang.apply("system", preferredLanguages: ["zh-Hans-CN"])
    }

    override func tearDown() {
        if let savedSettings {
            _ = hb_vault_put(Vault.shared.vault, savedSettings)
            hb_obj_free(savedSettings)
        }
        savedSettings = nil
        Lang.apply("system")
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private func dismissSheets(in window: NSWindow) {
        while let sheet = window.attachedSheet {
            window.endSheet(sheet)
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testAppearancePanelLanguageControlDefaultsToSystemAndSwitchesCleanly() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { dismissSheets(in: window); window.close() }
        let panel = AppearancePanel()
        panel.frame = window.contentView!.bounds
        window.contentView!.addSubview(panel)
        panel.layoutSubtreeIfNeeded()

        let pop = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSPopUpButton }.first {
            $0.accessibilityIdentifier() == "appearance-language"
        })
        let restartRow = try XCTUnwrap(descendants(panel).first {
            $0.accessibilityIdentifier() == "appearance-language-restart-row"
        })
        XCTAssertEqual(pop.itemTitles, [L("跟随系统"), "简体中文", "English"])
        XCTAssertEqual(pop.indexOfSelectedItem, 0)
        XCTAssertTrue(restartRow.isHidden)

        // Switching to English persists canonical value and shows restart row
        pop.selectItem(at: 2)
        pop.sendAction(pop.action, to: pop.target)
        XCTAssertEqual(Vault.shared.setting("language"), "en")
        XCTAssertEqual(Lang.loadStartupSetting(), .en)
        XCTAssertFalse(restartRow.isHidden)
        dismissSheets(in: window)

        // Switching to Simplified Chinese persists canonical value
        pop.selectItem(at: 1)
        pop.sendAction(pop.action, to: pop.target)
        XCTAssertEqual(Vault.shared.setting("language"), "zh_CN")
        XCTAssertEqual(Lang.loadStartupSetting(), .zhHans)
        XCTAssertFalse(restartRow.isHidden)
        dismissSheets(in: window)

        // Switching back to Follow System hides restart row (matches applied choice)
        pop.selectItem(at: 0)
        pop.sendAction(pop.action, to: pop.target)
        XCTAssertEqual(Vault.shared.setting("language"), "system")
        XCTAssertEqual(Lang.loadStartupSetting(), .system)
        XCTAssertTrue(restartRow.isHidden)
    }

    func testSidebarSectionsHavePureSimplifiedChineseAndPureEnglishLabels() {
        Lang.apply("zh_CN")
        let zhTitles = kSections.map(\.title)
        XCTAssertEqual(zhTitles.count, 10)
        for title in zhTitles {
            XCTAssertTrue(title.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) },
                          "Expected Simplified Chinese section title, got: \(title)")
        }

        let enTable = [
            L("主机"): "Hosts",
            L("密钥链"): "Keychain",
            L("端口转发"): "Port Forwarding",
            L("代码片段"): "Snippets",
            L("已知主机"): "Known Hosts",
            L("日志"): "Logs",
            L("共享会话"): "Shared sessions",
            L("外观与终端"): "Appearance & terminal",
            L("账号与同步"): "Account & sync",
            L("会话"): "Session",
        ]
        Lang.apply("en", enTable: enTable)
        let enTitles = kSections.map(\.title)
        for title in enTitles {
            XCTAssertFalse(title.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) },
                           "Expected English section title without CJK, got: \(title)")
        }
    }
}
