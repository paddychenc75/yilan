import Foundation
import Testing
@testable import Yilan

/// 字符串目录的源文件（和测试同一个仓库）
private func catalog(_ name: String) throws -> [String: Any] {
    // scripts/run-tests.sh 把字符串目录也镜像到 /tmp（避开读桌面时等系统授权）
    let dir = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Yilan/Resources")
    let url = dir.appendingPathComponent("\(name).xcstrings")
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    return try #require(json)
}

/// 一条翻译里所有要显示的文字（普通、单复数、多个数量的替换）
private func values(_ localization: [String: Any]) -> [String] {
    var result: [String] = []
    if let unit = localization["stringUnit"] as? [String: Any] { result.append(unit["value"] as? String ?? "") }
    if let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any] {
        result += plural.values.compactMap { $0 as? [String: Any] }.flatMap(values)
    }
    if let substitutions = localization["substitutions"] as? [String: Any] {
        result += substitutions.values.compactMap { $0 as? [String: Any] }.flatMap(values)
    }
    return result
}

/// 格式占位符（%@、%lld、%1$lld 等），按种类数个数，用来对比中英文的参数是否一致
private func placeholders(_ text: String) -> [String] {
    let pattern = /%(?:\d+\$)?(lld|ld|d|@|lf|f)/
    return text.matches(of: pattern).map { String($0.output.1) }.sorted()
}

@Suite("界面文字")
struct LocalizationTests {
    @Test("字符串目录里每一条都有英文翻译", arguments: ["Localizable", "InfoPlist"])
    func everyKeyHasEnglish(_ name: String) throws {
        let root = try catalog(name)
        #expect(root["sourceLanguage"] as? String == "zh-Hans")
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        #expect(!strings.isEmpty)
        for (key, entry) in strings {
            if entry["shouldTranslate"] as? Bool == false { continue }   // 语言名称等不翻译的
            let en = (entry["localizations"] as? [String: Any])?["en"] as? [String: Any]
            let texts = en.map(values) ?? []
            #expect(!texts.isEmpty, "缺少英文：\(key)")
            #expect(!texts.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }, "英文是空的：\(key)")
            // 没有单复数变化的条目：参数个数和种类要和中文一致
            if let unit = en?["stringUnit"] as? [String: Any], en?["substitutions"] == nil, let value = unit["value"] as? String {
                #expect(unit["state"] as? String == "translated", "英文还没确认：\(key)")
                #expect(placeholders(value) == placeholders(key), "参数和中文不一致：\(key)")
            }
        }
    }

    @Test("程序里带了简体中文和英文")
    func bundleLocalizations() throws {
        #expect(Bundle.main.developmentLocalization == "zh-Hans")
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["zh-Hans", "en"]))
        let path = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let en = try #require(Bundle(path: path))
        #expect(en.localizedString(forKey: "通用", value: nil, table: nil) == "General")
        #expect(en.localizedString(forKey: "toolbar.select", value: nil, table: nil) == "Select")
        #expect(en.localizedString(forKey: "cheatSheet.group.selecting", value: nil, table: nil) == "Selecting")
        #expect(en.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist") == "Yilan")
    }

    @Test("英文的单复数和数字格式")
    func englishPlurals() {
        let en = Locale(identifier: "en_US")
        #expect(DropSummary.countText(images: 1, videos: 0, locale: en) == "1 file: 1 photo")
        #expect(DropSummary.countText(images: 1, videos: 1, locale: en) == "2 files: 1 photo, 1 video")
        #expect(DropSummary.countText(images: 0, videos: 3, locale: en) == "3 files: 3 videos")
        #expect(DropSummary.countText(images: 1000, videos: 0, locale: en) == "1,000 files: 1,000 photos")
        #expect(DropSummary.countText(images: 2, videos: 1, inParentFolder: true, locale: en) == "3 files in its folder: 2 photos, 1 video")
        #expect(DropSummary.countText(images: 0, videos: 0, locale: en) == "No photos or videos in this folder")
    }

    @Test("中文的数量也按地区格式化")
    func chineseNumbers() {
        #expect(DropSummary.countText(images: 1000, videos: 0, locale: Locale(identifier: "zh-Hans")) == "共 1,000 个文件：1,000 张图片")
    }

    @Test("大小、时长、数量跟着地区格式化")
    func formatting() {
        let en = Locale(identifier: "en_US")
        #expect(Formatting.fileSize(3_900_000, locale: en) == "3.9 MB")
        #expect(Formatting.fileSize(0, locale: en) == "0 bytes")
        #expect(Formatting.duration(42.4, locale: en) == "0:42")
        #expect(Formatting.duration(4083, locale: en) == "1:08:03")
        #expect(Formatting.count(1000, locale: en) == "1,000")
        #expect(Formatting.count(1000, locale: Locale(identifier: "de_DE")) == "1.000")
    }
}

/// 每个测试用一份独立的 UserDefaults，不碰真实设置
private func freshDefaults() -> (defaults: UserDefaults, name: String) {
    let name = "yilan-lang-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return (defaults, name)
}

@Suite("界面语言设置")
@MainActor
struct LanguageSettingsTests {
    @Test("跟随系统：系统语言是中文或英文就用它，否则用英文")
    func resolveSystem() {
        #expect(AppLanguage.resolve(systemPreferred: ["zh-Hans-CN", "en-CN"]) == .simplifiedChinese)
        #expect(AppLanguage.resolve(systemPreferred: ["en-GB", "zh-Hans"]) == .english)
        #expect(AppLanguage.resolve(systemPreferred: ["zh-Hant-TW"]) == .simplifiedChinese)
        #expect(AppLanguage.resolve(systemPreferred: ["fr-FR", "zh-Hans"]) == .simplifiedChinese)
        #expect(AppLanguage.resolve(systemPreferred: ["ja-JP", "fr-FR"]) == .english)
        #expect(AppLanguage.resolve(systemPreferred: []) == .english)
        #expect(AppLanguage.english.resolved(systemPreferred: ["zh-Hans"]) == .english)
        #expect(AppLanguage.system.resolved(systemPreferred: ["de"]) == .english)
    }

    @Test("系统语言里没有中文和英文时才需要改成英文")
    func fallback() {
        #expect(AppLanguage.needsFallback(systemPreferred: ["ja-JP", "fr-FR"]))
        #expect(!AppLanguage.needsFallback(systemPreferred: ["ja-JP", "en-US"]))
        #expect(!AppLanguage.needsFallback(systemPreferred: ["zh-Hant-HK"]))
    }

    @Test("选具体语言时写 AppleLanguages，跟随系统时删掉")
    func storesAppleLanguages() {
        // 只看这份存储自己写了什么（object(forKey:) 会读到系统全局的 AppleLanguages）
        let (defaults, name) = freshDefaults()
        let stored = { defaults.persistentDomain(forName: name) ?? [:] }
        let settings = LanguageSettings(defaults: defaults, running: .simplifiedChinese, systemPreferred: { ["zh-Hans"] })
        #expect(settings.choice == .system)
        settings.choice = .english
        #expect(stored()["AppleLanguages"] as? [String] == ["en"])
        #expect(LanguageSettings(defaults: defaults, running: .english).choice == .english)
        settings.choice = .simplifiedChinese
        #expect(stored()["AppleLanguages"] as? [String] == ["zh-Hans"])
        settings.choice = .system
        #expect(stored()["AppleLanguages"] == nil)
        #expect(stored()[LanguageSettings.Key.choice] == nil)
        #expect(LanguageSettings.storedChoice(in: defaults) == .system)
    }

    @Test("新选择和正在用的语言不一样时才提示重新打开")
    func needsRelaunch() {
        let settings = LanguageSettings(defaults: freshDefaults().defaults, running: .simplifiedChinese, systemPreferred: { ["zh-Hans-CN"] })
        #expect(!settings.needsRelaunch)
        settings.choice = .english
        #expect(settings.needsRelaunch)
        settings.choice = .simplifiedChinese
        #expect(!settings.needsRelaunch)   // 和跟随系统的结果一样
        let japanese = LanguageSettings(defaults: freshDefaults().defaults, running: .english, systemPreferred: { ["ja-JP"] })
        #expect(!japanese.needsRelaunch)   // 跟随系统 → 英文，正是现在的语言
        japanese.choice = .simplifiedChinese
        #expect(japanese.needsRelaunch)
    }

    @Test("重新打开时去掉 -AppleLanguages 参数，其他参数保留")
    func relaunchArguments() {
        #expect(LanguageSettings.relaunchArguments(["-AppleLanguages", "(en)", "--defaults-suite=shot", "/tmp/a.jpg"])
                == ["--defaults-suite=shot", "/tmp/a.jpg"])
        #expect(LanguageSettings.relaunchArguments([]) == [])
    }
}

@Suite("英文的单复数：数量是 1 时不出现「1 items」")
struct EnglishPluralTests {
    private func en(_ key: String, _ args: CVarArg...) throws -> String {
        let bundle = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: Locale(identifier: "en"), arguments: args)
    }

    @Test("数量为 1 和 2 时英文分别用单数和复数")
    func singularAndPlural() throws {
        // v0.7 CW-72 文案统一，负责人 2026-12-08 同意：旧键「将 %lld 个项目移到废纸篓？」已废弃删除，改测在用的键（括号为空），期望英文不变
        #expect(try en("将 %lld 项%@移到废纸篓？", 1, "") == "Move 1 item to the Trash?")
        #expect(try en("将 %lld 项%@移到废纸篓？", 2, "") == "Move 2 items to the Trash?")
        #expect(try en("已将 %lld 项移到废纸篓", 1) == "Moved 1 item to the Trash")
        #expect(try en("已给 %lld 项添加标签“%@”", 1, "Yellow") == "Added tag “Yellow” to 1 item")
        #expect(try en("已给 %lld 项添加标签“%@”", 3, "Yellow") == "Added tag “Yellow” to 3 items")
        #expect(try en("已移除 %lld 项的标签“%@”", 1, "Red") == "Removed tag “Red” from 1 item")
        #expect(try en("已移动 %lld 项到“%@”", 1, "dest") == "Moved 1 item to “dest”")
        #expect(try en("已移动 %lld 项到“%@”", 4, "dest") == "Moved 4 items to “dest”")
        #expect(try en("已复制 %lld 项到“%@”", 1, "dest") == "Copied 1 item to “dest”")
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(try en("已复制 %lld 项到“%@”，其中 %lld 项重名，已加序号。", 2, "dest", 1)
                == "Copied 2 items to “dest”. 1 was renamed to avoid duplicates.")
        #expect(try en("已停止：%lld 项已移动，%lld 项没有移动", 1, 3) == "Stopped: 1 item moved, 3 not moved")
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(try en("已拷贝 %1$lld 项，另有 %2$lld 项已经不在原处。", 1, 1) == "Copied 1 item. 1 more is no longer there.")
        // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：批量打星写「项」，不再有「视频已跳过」（VR-21）
        #expect(try en("已给 %lld 项评 %lld 星", 1, 1) == "Rated 1 item 1 star")
        #expect(try en("已给 %lld 项评 %lld 星", 2, 5) == "Rated 2 items 5 stars")
        // v0.7 CW-51 文案统一，负责人 2026-12-08 同意：be 动词跟着不能保存的项数变
        #expect(try en("%lld 项里有 %lld 项所在的位置不能保存标签", 3, 1) == "1 of 3 items is in a location that can’t save tags")
        #expect(try en("%lld 项里有 %lld 项所在的位置不能保存标签", 3, 2) == "2 of 3 items are in a location that can’t save tags")
        #expect(try en("%@ · %lld 项", "Red", 1) == "Red · 1 item")
        // v0.7 CW-43 文案统一，负责人 2026-12-08 同意
        #expect(try en("显示 %lld / 共 %lld 项", 1, 1) == "Showing 1 of 1 item")
        #expect(try en("%lld 声道", 1) == "1 Channel")
        #expect(try en("，%lld 张受保护的照片没有删除", 1) == ". 1 protected photo was kept.")
        // v0.8 文案审读（2026-12-20，G59–G62）：文件格式页和拆成两项的说明，数到 1 时用单数
        #expect(try en("%lld 种默认用一览打开", 1) == "1 opens with Yilan")
        #expect(try en("%lld 种默认用一览打开", 2) == "2 open with Yilan")
        #expect(try en("已改 %lld 种。你在系统确认框里选择了保留原来的应用，已停止，剩下 %lld 种没有改。", 3, 1)
                == "Changed 3. You kept the current app in the macOS prompt, so Yilan stopped; 1 wasn’t changed.")
        #expect(try en("已改 %lld 种。你在系统确认框里选择了保留原来的应用，已停止，剩下 %lld 种没有改。", 3, 2)
                == "Changed 3. You kept the current app in the macOS prompt, so Yilan stopped; 2 weren’t changed.")
        #expect(try en("已改 %lld 种，%lld 种 macOS 没有接受，仍由原来的应用打开。", 4, 1)
                == "Changed 4. macOS didn’t accept 1 format; it still opens in its previous app.")
        #expect(try en("已改 %lld 种，%lld 种 macOS 没有接受，仍由原来的应用打开。", 4, 2)
                == "Changed 4. macOS didn’t accept 2 formats; they still open in their previous apps.")
        #expect(try en("%lld 项的两个文件不是同一张照片，已拆成两项，只处理显示的那个文件。", 2)
                == "2 items’ two files aren’t the same photo. They’ve been split into separate items, and only the files shown are affected.")
        #expect(try en("已把 %lld 种格式交还给系统自带应用（预览 / Safari / QuickTime Player）。", 1)
                == "Handed 1 format back to the built-in apps (Preview / Safari / QuickTime Player).")
    }

    @Test("英文里带数量的项目、照片、视频、文件、格式，都按数量变化（不是固定的复数）")
    func noFixedPluralNouns() throws {
        let dir = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Yilan/Resources")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Localizable.xcstrings"))) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: Any])
        let pattern = try NSRegularExpression(pattern: "%(\\d\\$)?lld (items?|photos?|videos?|files?|formats?|tags?|Items|File Paths|Channels)\\b")
        var fixed: [String] = []
        for (key, value) in strings {
            guard let en = ((value as? [String: Any])?["localizations"] as? [String: Any])?["en"] as? [String: Any],
                  en["variations"] == nil, en["substitutions"] == nil,
                  let text = (en["stringUnit"] as? [String: Any])?["value"] as? String else { continue }
            if pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { fixed.append(key) }
        }
        #expect(fixed.isEmpty, "\(fixed)")
    }
}
