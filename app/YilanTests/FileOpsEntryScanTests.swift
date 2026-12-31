import Foundation
import Testing
@testable import Yilan

// v0.7：防止绕过「列表只有一处生成」「界面读按项合并好的值」「动用户文件只有一个入口」的源码扫描（技术方案第四部分 7.3）。
// C2 做第 2、3 条；C3 做第 1 条（磁盘函数的白名单、系统文件调用按文件记基线次数）

@Suite("源码扫描：列表和按项显示的统一入口")
struct FileOpsEntryScanTests {
    /// Swift 正则的 `\b` 默认按自然语言分词，`default.removeItem` 的点后面不算词边界，会漏数；扫源码一律用简单边界
    private static func scan(_ pattern: String) throws -> Regex<AnyRegexOutput> {
        try Regex(pattern).wordBoundaryKind(.simple)
    }

    @Test("扫描本身：点后面的调用、后面还跟着点的名字都认得出来")
    func scannerSeesDottedNames() throws {
        #expect("try FileManager.default.removeItem(at: url)".contains(try Self.scan(#"\bremoveItem\("#)))
        #expect("model.tags.count".contains(try Self.scan(#"model\.tags\b"#)))
        #expect("Yilan.OpUnit(".contains(try Self.scan(#"\bOpUnit\("#)))
        #expect(!"menu.tryRemoveItem(x) xremoveItem(y)".contains(try Self.scan(#"\bremoveItem\("#)))
    }

    /// 第 2 条：Views/ 下不直接读按文件记的星级、标签、锁定表，一律读 display*（骨架 1.4）
    @Test("Views/ 下不出现 model.ratings、model.tags、model.thumbnailTags、model.protectedURLs")
    func viewsReadDisplayTables() throws {
        let pattern = try Self.scan(#"model\.(ratings|tags|thumbnailTags|protectedURLs)\b"#)
        var hits: [String] = []
        for file in try T5.sources() where file.path.hasPrefix("Views/") {
            for (i, line) in file.lines.enumerated() where line.contains(pattern) {
                hits.append("\(file.path):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(hits.isEmpty, "界面要读 displayRatings / displayTags / displayProtected：\n\(hits.joined(separator: "\n"))")
    }

    /// 第 3 条：列表只在 BrowserModel+List.swift 里生成
    @Test("Model/BrowserModel*.swift 里不出现 FolderScanner.naturalSorted( 和 replaceItems(（除 +List.swift）")
    func listBuiltInOnePlace() throws {
        var hits: [String] = []
        let files = try T5.sources().filter { $0.path.hasPrefix("Model/BrowserModel") && $0.path != "Model/BrowserModel+List.swift" }
        #expect(files.count > 10)
        for file in files {
            for (i, line) in file.lines.enumerated()
            where line.contains("FolderScanner.naturalSorted(") || line.contains("replaceItems(") {
                hits.append("\(file.path):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(hits.isEmpty, "文件夹内容变了要调 replaceFiles / noteCreatedFile：\n\(hits.joined(separator: "\n"))")
    }

    // MARK: - 第 1 条：动用户文件的函数只许出现在白名单文件里（C3）

    /// 写法 → 允许出现的文件（相对 app/Yilan）
    private static let allowed: [(pattern: String, files: Set<String>)] = [
        // 进出废纸篓：磁盘那一层，加撤销导出（+Export）
        (#"TrashService\.(trash|restore)\("#, ["Model/Trash.swift", "Model/BatchTrash.swift", "Model/BrowserModel+Export.swift"]),
        // 磁盘那一层的入口：只在上层的删除、移动、复制（以后加 +Pairs 的只删一半）
        (#"BatchTrash\.(run|restore)\(|BatchTransfer\.(run|moveBack)\("#,
         ["Model/BrowserModel+Trash.swift", "Model/BrowserModel+Batch.swift", "Model/BrowserModel+Transfer.swift", "Model/BrowserModel+Pairs.swift"]),
        // 放一个文件、不覆盖的改名：只在 BatchTransfer 里（以后加 A 的存当前画面 FrameGrabber；
        // 导出短片把自己的临时文件改成正式名字，不覆盖同名文件）
        (#"BatchTransfer\.place\(|renameExclusive\("#, ["Model/BatchTransfer.swift", "Stage/FrameGrabber.swift", "Export/MovieExporter.swift"]),
        (#"FinderTagWriter\.apply\("#, ["Model/BrowserModel+TagEditing.swift"]),
        (#"(ratingWriter|writer)\.enqueue\("#, ["Model/BrowserModel+Rating.swift"]),
        // 改锁定：只给复制时一览自己的副本
        (#"FileLock\.setLocked\("#, ["Model/BatchTransfer.swift"]),
        // OpUnit 只有 planUnits 造得出来；测试用的构造在产品代码里不许出现（U8）
        (#"\bOpUnit\("#, ["Model/FileOps.swift"]),
        (#"OpUnit\.forTesting\("#, []),
    ]

    @Test("删除、移动、复制、改名、打星、打标签、改锁定的调用只在白名单文件里（防线 D2）")
    func diskCallsWhitelisted() throws {
        let sources = try T5.sources()
        #expect(sources.contains { $0.path == "Model/FileOps.swift" })
        var hits: [String] = []
        for rule in Self.allowed {
            let regex = try Self.scan(rule.pattern)
            for file in sources where !rule.files.contains(file.path) {
                for (i, line) in file.lines.enumerated() where line.contains(regex) {
                    hits.append("\(file.path):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(hits.isEmpty, "这些调用要经过统一入口（planUnits → BatchTrash / BatchTransfer）：\n\(hits.joined(separator: "\n"))")
    }

    /// 系统的删除、移动、复制调用每个文件里的次数（v0.7 C3 时的基线，和 0.6.0 相同：BatchTransfer 里少了一处无条件删副本，
    /// 多了 Disk.remove 的默认实现，只经 removeOwnCopy / removeMovedOriginal 调用）。多出一处就失败：要人看过再改基线
    private static let baseline: [String: Int] = [
        "Export/MovieExporter.swift": 1,   // 导出短片结束时删自己的临时文件
        "Export/RawExport.swift": 3,
        "Export/RotationLeftovers.swift": 2,   // 旧版留在缓存里的副本
        "Imaging/ThumbnailCache.swift": 2,
        "Metadata/RatingFileIO.swift": 1,
        "Metadata/SafeReplace.swift": 6,
        "Model/BatchTransfer.swift": 5,
        "Model/FrameSession.swift": 1,   // 清除署名：删一览自己存的那份
        "Model/Trash.swift": 3,
        "Model/Wallpaper.swift": 2,
        "Stage/FrameGrabber.swift": 1,   // v0.7 A11：存当前画面失败时删自己的临时文件
        "Views/ContextMenu.swift": 1,   // NSMenu.removeItem，不是文件
    ]

    @Test("removeItem( / moveItem( / copyItem( / trashItem( / replaceItemAt( 和基线一样（防线 D5）")
    func fileSystemCallsBaseline() throws {
        let regex = try Self.scan(#"\b(removeItem|moveItem|copyItem|trashItem|replaceItemAt)\("#)
        var over: [String] = [], loose: [String] = []
        var total = 0
        for file in try T5.sources() {
            let count = file.lines.reduce(0) { $0 + $1.matches(of: regex).count }
            total += count
            let limit = Self.baseline[file.path] ?? 0
            if count > limit { over.append("\(file.path)：\(count) 处，基线 \(limit)") }
            if count < limit { loose.append("\(file.path)：\(count) 处，基线 \(limit)") }
        }
        // 基线偏大时，以后多出来的调用不会被发现
        #expect(loose.isEmpty, "调用少了，把基线改小：\n\(loose.joined(separator: "\n"))")
        #expect(total > 0, "一处都没数到，是扫描坏了")
        #expect(over.isEmpty, "新增了直接动文件的系统调用，看过之后再改基线：\n\(over.joined(separator: "\n"))")
    }
}
