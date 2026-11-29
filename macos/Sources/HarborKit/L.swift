import Foundation

/// UI 文案统一入口：msgid = 简体中文源串；en 目录由构建脚本
/// 把 po/en.po 转成 bundle 内 en.strings。运行时按 settings.language
/// 解析：en → 查表；zh_CN/无表 → 原样返回简体中文。默认跟随系统语言，
/// 语言切换需重启生效（linux 同：LANGUAGE 环境变量在进程启动时装配）。
public enum Lang {
    /// 持久化语言选项（与 core/src/vault.c 及 linux 一致）。
    public enum Choice: String, CaseIterable {
        case system = "system"
        case zhHans = "zh_CN"
        case en     = "en"

        /// 兼容历史值与常见 BCP-47/POSIX 写法：
        /// nil / "" / "system" → .system；
        /// "zh" / "zh_CN" / "zh-Hans" 等 → .zhHans；
        /// "en" / "en_US" / "en-US" 等 → .en。
        public static func parse(_ raw: String?) -> Choice {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else {
                return .system
            }
            let lower = trimmed.lowercased()
            if lower == "system" { return .system }
            if lower == "zh" || lower.hasPrefix("zh_") || lower.hasPrefix("zh-") {
                return .zhHans
            }
            if lower == "en" || lower.hasPrefix("en_") || lower.hasPrefix("en-") {
                return .en
            }
            return .system
        }
    }

    /// 本次启动应用的语言配置项（"system" | "zh_CN" | "en"）。
    public private(set) static var appliedChoice: Choice = .system
    /// 本次实际生效的界面语言（"zh" | "en"）。
    public private(set) static var activeCode: String = "zh"
    /// 已解析的翻译表；nil = 简体中文（msgid 直通）。
    public private(set) static var table: [String: String]?
    /// C 指针缓存：给 core hb_set_translator 的返回必须长存，
    /// 以译文去重保存，避免重复 strdup 与悬垂指针。
    private static var cStringPool: [String: UnsafePointer<CChar>] = [:]
    private static var tableC: [String: UnsafePointer<CChar>] = [:]

    /// 按系统首选语言顺序决定默认界面语言：首个命中的支持语言（zh → "zh"，
    /// en → "en"）；未命中则回退 "en"。
    public static func systemLanguage(
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        for raw in preferredLanguages {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if tag.hasPrefix("zh") { return "zh" }
            if tag.hasPrefix("en") { return "en" }
        }
        return "en"
    }

    /// settings.language → 有效语言 "zh" | "en"。
    public static func effective(
        _ setting: String?,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> String {
        switch Choice.parse(setting) {
        case .en:     return "en"
        case .zhHans: return "zh"
        case .system: return systemLanguage(preferredLanguages: preferredLanguages)
        }
    }

    /// bundle 里的 en 表（Resources/en.strings，OpenStep plist）。
    public static func loadEn(from bundle: Bundle = .main) -> [String: String]? {
        guard let u = bundle.url(forResource: "en",
                                 withExtension: "strings"),
              let d = NSDictionary(contentsOf: u) as? [String: String],
              !d.isEmpty
        else { return nil }
        return d
    }

    /// 应用语言：生效语言为 en → 装表（含 C 指针缓存），否则置空。
    public static func apply(
        _ setting: String?,
        preferredLanguages: [String] = Locale.preferredLanguages,
        enTable: [String: String]? = nil,
        bundle: Bundle = .main
    ) {
        let choice = Choice.parse(setting)
        let code = effective(setting, preferredLanguages: preferredLanguages)
        appliedChoice = choice
        activeCode = code
        table = code == "en" ? (enTable ?? loadEn(from: bundle)) : nil
        var tc: [String: UnsafePointer<CChar>] = [:]
        for (k, v) in table ?? [:] {
            if let existing = cStringPool[v] {
                tc[k] = existing
            } else if let dup = strdup(v) {
                let ptr = UnsafePointer(dup)
                cStringPool[v] = ptr
                tc[k] = ptr
            }
        }
        tableC = tc
    }

    /// 解析数据目录（与 Vault.swift 保持一致）。
    public static func dataDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let d = environment["HARBOR_DATA_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: d)
        }
        return FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Harbor")
    }

    /// 启动期读取设备本地语言设置（不打开 Vault，避免触发 DEK 弹窗）。
    /// 优先读 <dataDir>/language；非隔离环境下兼容旧版 UserDefaults 键。
    public static func loadStartupSetting(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard
    ) -> Choice {
        let file = dataDirectory(environment: environment)
            .appendingPathComponent("language")
        if let raw = try? String(contentsOf: file, encoding: .utf8),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Choice.parse(raw)
        }
        let isolated = !(environment["HARBOR_DATA_DIR"] ?? "").isEmpty
        if !isolated, let legacy = defaults.string(forKey: "harbor.language") {
            return Choice.parse(legacy)
        }
        return .system
    }

    /// 持久化启动期语言镜像；非隔离实例同步 AppleLanguages 以便系统对话框一致。
    public static func persistSetting(
        _ setting: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard
    ) {
        let choice = Choice.parse(setting)
        let dir = dataDirectory(environment: environment)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let file = dir.appendingPathComponent("language")
        try? (choice.rawValue + "\n").write(
            to: file, atomically: true, encoding: .utf8)
        let isolated = !(environment["HARBOR_DATA_DIR"] ?? "").isEmpty
        if !isolated {
            defaults.set(choice.rawValue, forKey: "harbor.language")
            switch choice {
            case .en:     defaults.set(["en"], forKey: "AppleLanguages")
            case .zhHans: defaults.set(["zh-Hans"], forKey: "AppleLanguages")
            case .system: defaults.removeObject(forKey: "AppleLanguages")
            }
        }
    }

    /// core hb_set_translator 的查表实现：命中 → 长存 C 串，否则 NULL。
    public static func cTranslate(_ msgid: UnsafePointer<CChar>?)
        -> UnsafePointer<CChar>? {
        guard let msgid else { return nil }
        return tableC[String(cString: msgid)]
    }
}

public func L(_ zh: String) -> String {
    Lang.table?[zh] ?? zh
}
