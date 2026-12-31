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

/// 界面都用公用组件：按钮要有公用样式，确认框外壳只有一份。只扫文件，不跑界面。
/// 确实要自己写的，加进下面的名单并写明理由；清单见 changes/v0.9/acceptance/面板统一/组件排查.md
@Suite("界面用公用组件")
struct ComponentUsageTests {
    /// 允许用 `.plain` 的文件：最多几处，为什么
    static let plain: [String: (count: Int, why: String)] = [
        "Views/CameraEffectStage.swift": (2, "快门和前后键画在相机图片上"),
        "Views/CameraPreviewPopover.swift": (1, "黄色小标签，悬停换标签的底"),
        "Views/CaptureFilterViews.swift": (3, "列表行里的勾选、箭头、名字，等设计"),
        "Views/Components/YilanCatalog.swift": (1, "组件本体"),
        "Views/Components/YilanComponents.swift": (1, "组件本体"),
        "Views/FilterViews.swift": (1, "分段里自己画滑块的一格"),
        "Views/FrameEditor.swift": (1, "整页的底样式"),
        "Views/HallEffectStage.swift": (1, "按钮就是照片"),
        "Views/InfoPanel.swift": (1, "带常驻底的小圆键，等设计"),
        "Views/ShortcutTable.swift": (1, "键帽自己画悬停"),
        "Views/SidebarBranchCells.swift": (1, "“回到”胶囊，等设计"),
        "Views/SidebarView.swift": (2, "列表行里的箭头和整行，等设计"),
        "Views/SlideshowBar.swift": (1, "旧的间隔按钮，应用里不会出现"),
        "Views/SuspendedEffectStage.swift": (1, "按钮就是照片"),
        "Views/ThumbnailDock.swift": (3, "格式段、“正在看 RAW”标签和“回到”胶囊"),
        "Views/ZoomControl.swift": (1, "旧的标题栏缩放，等设计"),
    ]

    /// 自己画厚玻璃外壳的文件。确认框一律用 YilanDialogCard
    static let shells: [String: String] = [
        "Views/Components/YilanDialog.swift": "公用确认框本体",
        "Views/CheatSheet.swift": "快捷键速查表，等压暗底能点一下关闭再合并",
        "Views/FilterViews.swift": "筛选条件的悬停信息卡，等设计",
        "Views/GlassTip.swift": "公用悬停提示本体",
    ]

    static func views() throws -> [(path: String, text: String)] {
        try T5.sources().filter { $0.path.hasPrefix("Views/") }.map { source in
            (source.path, source.lines.map { line in
                line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : line
            }.joined(separator: "\n"))
        }
    }

    @Test("没有样式的 .plain 按钮不再增加，每处都写了理由")
    func plainButtons() throws {
        for file in try Self.views() {
            let found = file.text.components(separatedBy: ".buttonStyle(.plain)").count - 1
            #expect(found <= Self.plain[file.path]?.count ?? 0, "\(file.path) 有 \(found) 处 .plain，改用 YilanActionStyle、YilanItemStyle 或 YilanIconButton")
        }
    }

    @Test("用了按钮的文件都设了按钮样式，系统菜单和系统提示框除外")
    func buttonsHaveStyle() throws {
        for file in try Self.views() where file.text.contains(/\bButton[ ({]/) {
            #expect(file.text.contains(".buttonStyle(") || Self.systemOnly.contains(file.path), "\(file.path) 的按钮没有样式")
        }
    }

    /// 只有系统按钮，或看不见、只接键盘的按钮（确认框的 Esc）
    static let systemOnly: Set<String> = ["Views/Components/YilanDialog.swift"]

    @Test("确认框外壳和压暗底只有一份")
    func oneDialogShell() throws {
        for file in try Self.views() {
            if file.text.contains(".thickGlass(") { #expect(Self.shells[file.path] != nil, "\(file.path) 另起了外壳，改用 YilanDialogCard") }
            #expect(!file.text.contains("framePanel("), "\(file.path) 又用回了旧的相框外壳")
        }
    }

    @Test("分隔线只用 YilanDivider，系统的 Divider 只留在系统菜单里")
    func dividers() throws {
        for file in try Self.views() {
            #expect(!file.text.contains(/Rectangle\(\)\.fill\([^\n]*\)\.frame\(height: (1|Look\.hairline\(displayScale\))\)/), "\(file.path) 自己画了横线")
            if file.path != "Views/TitleBarControls.swift", file.path != "Views/ZoomControl.swift" {
                #expect(!file.text.contains(/(^|[^A-Za-z])Divider\(\)/), "\(file.path) 用了系统分隔线")
            }
        }
    }
}
