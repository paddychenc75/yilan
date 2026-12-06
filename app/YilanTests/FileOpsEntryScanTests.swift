import Foundation
import Testing
@testable import Yilan

// v0.7：防止绕过「列表只有一处生成」「界面读按项合并好的值」的源码扫描（技术方案第四部分 7.3）。
// C2 做第 2、3 条；第 1 条（磁盘函数的白名单）由 C3 加

@Suite("源码扫描：列表和按项显示的统一入口")
struct FileOpsEntryScanTests {
    /// 第 2 条：Views/ 下不直接读按文件记的星级、标签、锁定表，一律读 display*（骨架 1.4）
    @Test("Views/ 下不出现 model.ratings、model.tags、model.thumbnailTags、model.protectedURLs")
    func viewsReadDisplayTables() throws {
        let pattern = try Regex(#"model\.(ratings|tags|thumbnailTags|protectedURLs)\b"#)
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
}
