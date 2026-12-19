import Foundation
import Testing
@testable import Yilan

/// 视图里不写死颜色（v0.8 第二轮界面，技术方案第五部分第 4 节）：颜色、透明度都从 Look 取。
/// 只扫文件，不跑界面。现在只扫丙包这一轮改完的文件（下面的 files）；甲、乙改完后把他们的文件加进来，
/// 全部改完后可以把 files 换成“Views/ 下除了 Look.swift、Theme.swift 以外的全部文件”。
/// 确实要留的旧写法（这一轮没改的拖入遮罩、设置窗口的旧按钮等）在那一行末尾写 `// LookUsage: 允许（原因）`
@Suite("视图里不写死颜色（Look）")
struct LookUsageTests {
    /// 丙包的文件（技术方案第五部分 8.5）
    static let files = [
        "Views/GridItemView.swift", "Views/GridView.swift", "Views/GridChrome.swift", "Views/RootView+Cards.swift",
        "Views/StateCards.swift", "Views/WelcomeAndDrop.swift", "Views/VideoControlBar.swift", "Views/SpeedMenu.swift",
    ]

    /// 写死颜色的写法
    static let patterns = [
        "Color(red:", "NSColor(red:", "NSColor(srgbRed:", "NSColor(calibratedRed:", "Color(hex:",
        "Color(white:", "NSColor(white:", "NSColor(calibratedWhite:", ".opacity(0.", "withAlphaComponent(0.",
    ]

    static let allowMark = "// LookUsage: 允许"

    /// 找出违规的行：返回“文件:行号: 内容”
    static func violations(path: String, lines: [String]) -> [String] {
        var result: [String] = []
        for (n, line) in lines.enumerated() {
            let code = line.trimmingCharacters(in: .whitespaces)
            if code.hasPrefix("//") || line.contains(allowMark) { continue }
            if patterns.contains(where: { line.contains($0) }) { result.append("\(path):\(n + 1): \(code)") }
        }
        return result
    }

    @Test("丙包的视图文件里没有写死的颜色（白名单之外）")
    func noHardcodedColors() throws {
        let sources = try T5.sources()
        let found = sources.filter { Self.files.contains($0.path) }
        // 文件都找到了（改名、挪走时这里先报，不会悄悄少扫）
        #expect(Set(found.map(\.path)) == Set(Self.files))
        let bad = found.flatMap { Self.violations(path: $0.path, lines: $0.lines) }
        #expect(bad.isEmpty, "写死的颜色：\n\(bad.joined(separator: "\n"))")
    }

    @Test("扫描本身：写死的颜色查得出来，注释和标了允许的行不算")
    func scannerWorks() {
        let lines = ["let a = Color(red: 1, green: 0, blue: 0)", "// Color(white: 0.5)",
                     "x.opacity(0.4) \(Self.allowMark)（测试）", "y.fill(Look.separator)"]
        #expect(Self.violations(path: "t", lines: lines) == ["t:1: let a = Color(red: 1, green: 0, blue: 0)"])
    }
}
