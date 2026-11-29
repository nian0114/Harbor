import XCTest
@testable import HarborKit

final class LangTests: XCTestCase {
    override func tearDown() { Lang.apply("system") }

    func testChoiceParseNormalizesLegacyAndCanonicalValues() {
        XCTAssertEqual(Lang.Choice.parse(nil), .system)
        XCTAssertEqual(Lang.Choice.parse(""), .system)
        XCTAssertEqual(Lang.Choice.parse("system"), .system)
        XCTAssertEqual(Lang.Choice.parse("zh"), .zhHans)
        XCTAssertEqual(Lang.Choice.parse("zh_CN"), .zhHans)
        XCTAssertEqual(Lang.Choice.parse("zh-Hans"), .zhHans)
        XCTAssertEqual(Lang.Choice.parse("en"), .en)
        XCTAssertEqual(Lang.Choice.parse("en_US"), .en)
        XCTAssertEqual(Lang.Choice.parse("en-GB"), .en)
        XCTAssertEqual(Lang.Choice.parse("unknown"), .system)
    }

    func testSystemLanguageRespectsPreferredLanguagePriorityOrder() {
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]), "zh")
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: ["en-US", "zh-Hans-CN"]), "en")
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: ["ja-JP", "zh-Hans-CN", "en-US"]), "zh")
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: ["ja-JP", "en-GB", "zh-Hans-CN"]), "en")
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: ["fr-FR"]), "en")
        XCTAssertEqual(Lang.systemLanguage(preferredLanguages: []), "en")
    }

    func testEffective() {
        XCTAssertEqual(Lang.effective("en", preferredLanguages: ["zh-Hans-CN"]), "en")
        XCTAssertEqual(Lang.effective("zh", preferredLanguages: ["en-US"]), "zh")
        XCTAssertEqual(Lang.effective("zh_CN", preferredLanguages: ["en-US"]), "zh")
        XCTAssertEqual(Lang.effective("system", preferredLanguages: ["zh-Hans-CN", "en-US"]), "zh")
        XCTAssertEqual(Lang.effective("", preferredLanguages: ["en-US", "zh-Hans-CN"]), "en")
        let sys = Lang.effective("")
        XCTAssertTrue(sys == "en" || sys == "zh")
    }

    func testLPassthroughAndEnglishTableTranslation() {
        Lang.apply("zh_CN")
        XCTAssertEqual(Lang.appliedChoice, .zhHans)
        XCTAssertEqual(Lang.activeCode, "zh")
        XCTAssertEqual(L("主机"), "主机")
        XCTAssertEqual(L("hello"), "hello")

        let sampleTable = [
            L("主机"): "Hosts",
            L("代码片段"): "Snippets",
            L("跟随系统"): "System",
        ]
        Lang.apply("en", enTable: sampleTable)
        XCTAssertEqual(Lang.appliedChoice, .en)
        XCTAssertEqual(Lang.activeCode, "en")
        XCTAssertEqual(L("主机"), "Hosts")
        XCTAssertEqual(L("代码片段"), "Snippets")
        XCTAssertEqual(L("跟随系统"), "System")
        let cHit = "主机".withCString { Lang.cTranslate($0) }.map { String(cString: $0) }
        XCTAssertEqual(cHit, "Hosts")
    }

    func testTableApplyWithoutBundleFallsBackCleanly() {
        Lang.apply("en")   // 测试 runner 无 bundle 表 → nil → 直通
        XCTAssertEqual(L("主机"), "主机")
    }

    func testCTranslatorNilInChineseMode() {
        Lang.apply("zh_CN")
        let r = "中文".withCString { Lang.cTranslate($0) }
        XCTAssertNil(r)
    }

    func testStartupSettingDefaultsToSystemAndPersistsPerDataDir() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("harbor-lang-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let env = ["HARBOR_DATA_DIR": dir.path]

        XCTAssertEqual(Lang.loadStartupSetting(environment: env), .system)
        Lang.persistSetting("en", environment: env)
        XCTAssertEqual(Lang.loadStartupSetting(environment: env), .en)
        Lang.persistSetting("zh", environment: env)
        XCTAssertEqual(Lang.loadStartupSetting(environment: env), .zhHans)
        Lang.persistSetting("system", environment: env)
        XCTAssertEqual(Lang.loadStartupSetting(environment: env), .system)
    }
}
