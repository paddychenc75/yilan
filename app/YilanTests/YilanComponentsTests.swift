import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor @Suite("一览组件与内容基线")
struct YilanComponentsTests {
    @Test("VA3-14 翻页键保持 44 点点击范围，符号和热区按独立尺寸绘制")
    func pagerGeometry() {
        #expect(Look.pagerSymbolPointSize == 17 && Look.pagerArrowSize == 20)
        #expect(Look.pagerArrowNudge == 1)
        for next in [false, true] {
            for enabled in [false, true] {
                let arrow = NavArrow(isNext: next, enabled: enabled, hovered: true) {}
                #expect(NSHostingView(rootView: arrow).fittingSize == CGSize(width: 44, height: 44))
            }
        }
    }

    @Test("MO6-03 仅在允许动态时按下缩放，减弱动态和禁用时保持原尺寸")
    func pagerFeedback() {
        #expect(PagerButtonStyle.scale(for: .pressed, reduced: false) == 0.92)
        for state in [YilanControlState.idle, .hovered, .pressed, .disabled] {
            #expect(PagerButtonStyle.scale(for: state, reduced: true) == 1)
            if state != .pressed {
                #expect(PagerButtonStyle.scale(for: state, reduced: false) == 1)
            }
        }
    }

    @Test("VA1 组合反馈互斥，禁用优先")
    func states() {
        #expect(YilanControlState(enabled: false, pressed: true, selected: true, hovering: true) == .disabled)
        #expect(YilanControlState(enabled: true, pressed: true, selected: true, hovering: true) == .pressed)
        #expect(YilanControlState(enabled: true, pressed: false, selected: true, hovering: true) == .selected)
        #expect(YilanControlState(enabled: true, pressed: false, selected: false, hovering: true) == .hovered)
    }

    @Test("VA1 常驻底色的按钮悬停提亮，按下时只画一层，禁用保留原底色")
    func hoverFeedback() {
        for base in [Look.panelCloseFill, Look.fillButton] {
            #expect(YilanControlState.idle.fill(resting: base) == base)
            #expect(YilanControlState.disabled.fill(resting: base) == base)
            #expect(YilanControlState.hovered.fill(resting: base) == YilanColor.hoverOnFill)
            #expect(YilanControlState.pressed.fill(resting: base) == Look.fillPress)
            #expect(YilanControlState.selected.fill(resting: base) == Look.itemSelected)
        }
        #expect(YilanControlState.hovered.itemFill == Look.fillHover)
        let fills = [Look.fillHover, Look.fillButton, YilanColor.hoverOnFill, Look.fillPress]
        let alpha = fills.map { NSColor($0).alphaComponent }
        #expect(zip(alpha, alpha.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("VA1 图标的形状和状态不改变直径")
    func iconGeometry() {
        let standard = YilanIconButton(symbol: "play.fill", label: "播放") {}
        #expect(standard.glyph == 15)
        #expect(NSHostingView(rootView: standard).fittingSize == CGSize(width: 32, height: 32))
        for diameter: CGFloat in [27, 32, 34, 36] {
            for selected in [true, false] {
                let icon = YilanIconButton(symbol: "play.fill", label: "播放", selected: selected, diameter: diameter) {}
                let size = CGSize(width: diameter, height: diameter)
                #expect(NSHostingView(rootView: icon).fittingSize == size)
                #expect(NSHostingView(rootView: icon.disabled(true)).fittingSize == size)
            }
        }
    }

    @Test("VA1 非正方形工具槽中的图标反馈保持正圆，图文按钮仍铺满宽度")
    func roundFeedback() throws {
        for (width, height, circular) in [(34, 32, true), (36, 32, true), (32, 36, true), (72, 32, false)] {
            let button = Button {} label: {
                Color.clear.frame(width: CGFloat(width), height: CGFloat(height))
            }.buttonStyle(YilanItemStyle(circular: circular, restingFill: .white))
            let renderer = ImageRenderer(content: button)
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(image.pixelsWide == width * 2 && image.pixelsHigh == height * 2)
            let x = (0..<image.pixelsWide).filter { (image.colorAt(x: $0, y: height)?.alphaComponent ?? 0) > 0.5 }
            let y = (0..<image.pixelsHigh).filter { (image.colorAt(x: width, y: $0)?.alphaComponent ?? 0) > 0.5 }
            #expect(x.count == (circular ? 56 : 136))
            #expect(y.count == 56)
            #expect(x.first == width - x.count / 2 && y.first == height - y.count / 2)
        }
    }

    @Test("相框参数和复原共用同宽图文按钮，导出图标不撑高按钮")
    func frameLabels() {
        for symbol in ["slider.horizontal.3", "arrow.counterclockwise", "square.and.arrow.down", "square.and.arrow.up"] {
            for width: CGFloat in [120, 148] {
                let button = Button {} label: { YilanActionStyle.label("拍摄参数", symbol: symbol) }
                    .buttonStyle(YilanActionStyle(.secondary, minWidth: 0, fontSize: YilanMetrics.smallLabelSize, expand: true))
                    .frame(width: width)
                #expect(NSHostingView(rootView: button).fittingSize == CGSize(width: width, height: YilanMetrics.action))
            }
        }
    }

    @Test("VA1 选帧主次同高")
    func actions() {
        for role: YilanActionStyle.Role in [.primary, .secondary, .destructive, .accent] {
            let button = Button("取消") {}.buttonStyle(YilanActionStyle(role))
            let size = NSHostingView(rootView: button).fittingSize
            #expect(size.height == 34 && size.width >= 72)
        }
    }

    @Test("VA1 操作、设置、录键和提示按钮保留各自的字号与布局高度")
    func actionDensity() {
        let examples: [(YilanActionStyle, CGFloat, CGFloat)] = [
            (YilanActionStyle(.primary), 13, 34),
            (.settings(), 12, 26),
            (.recording(), 11.5, 22),
            (.hint(.secondary), 12, 26)
        ]
        for (style, fontSize, height) in examples {
            let button = Button("确认") {}.buttonStyle(style)
            #expect(style.fontSize == fontSize)
            #expect(NSHostingView(rootView: button).fittingSize.height == height)
        }
    }

    @Test("VA1 输入框的焦点和错误描边不改变布局")
    func fieldSurface() {
        for focused in [false, true] {
            for invalid in [false, true] {
                let field = Color.clear.frame(width: 188, height: 32)
                    .modifier(YilanFieldSurface(radius: YilanMetrics.fieldRadius, focused: focused, invalid: invalid))
                #expect(NSHostingView(rootView: field).fittingSize == CGSize(width: 188, height: 32))
            }
        }
    }

    @Test("VA1 侧栏停靠时网格、详情和底栏的两端位置稳定")
    func margin() {
        for width: CGFloat in [752, 816, 1048, 1208, 1504, 2096] {
            for grid in [true, false] {
                let bar = ViewingToolbarLayout(width: width, inset: 232, grid: grid, media: true,
                                               clear: true, name: 202, labels: .localized)
                let edge = DockGeometry.gridSideMargin(docked: true) + GridMetrics.boxInset
                #expect(bar.leading == edge && bar.trailing == edge)
                #expect(bar.requiredWidth <= width)
                #expect(width - 2 * edge == DockGeometry.width(contentWidth: width, stageInset: StageFrame.gap, fullScreen: false))
            }
        }
    }

    @Test("VA5 只有文件夹时可以分组，不显示筛选和放映")
    func foldersOnly() {
        for width: CGFloat in [640, 752, 1048, 1440] {
            let bar = ViewingToolbarLayout(width: width, inset: width > 640 ? 232 : 0, grid: true, media: false,
                                           clear: false, name: 220, labels: .localized, foldersOnly: true)
            #expect(bar.filterWidth == 0 && bar.actionWidth == 0 && bar.sortWidth >= 36)
            #expect(bar.browseWidth == bar.sortWidth + 8 && bar.requiredWidth <= width)
        }
    }

    @Test("VA2 入口与效果列表顺序独立于旧版偏好值")
    func effectOrder() {
        #expect(ViewingEffect.menuOrder == [.plain, .hall, .paper, .camera, .projector])
        #expect(Set(ViewingEffect.menuOrder) == Set(ViewingEffect.allCases))
        #expect(ViewingEffect(rawValue: 1) == .paper)
        #expect(ViewingEffect(rawValue: 4) == .projector)
    }

    @Test("VT-31 拷贝按钮加入后两种单行断点仍有足够拖动距离")
    func videoRow() {
        let settings = AppSettings(defaults: T5.suite().defaults)
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        let bar = VideoControlBar(video: video, settings: settings, onCopyFrame: {}, canCopyFrame: true)
        for full in [true, false] {
            let width = NSHostingView(rootView: bar.row(showsVolume: full)).fittingSize.width + (full ? 17 : 14)
            #expect(width <= (full ? Look.videoBarHidesVolumeBelow : Look.videoBarTwoRowsBelow))
        }
    }

    @Test("VA1-23 系统分段保留业务值、选项顺序和调用处的文案")
    func segments() {
        @MainActor final class State { var effect = ViewingEffect.paper }
        let state = State()
        let selection = Binding(get: { state.effect }, set: { state.effect = $0 })
        let options: [ViewingEffect] = [.hall, .paper]
        let control = YilanSegments("特效", options: options, selection: selection) {
            $0 == .hall ? "环幕" : "悬影"
        }
        #expect(control.options.map(control.title) == ["环幕", "悬影"])
        #expect(control.selection == .paper)
        control.selection = .hall
        #expect(state.effect == .hall)
    }

    @Test("VA1-23 勾选行保持行高，禁用时系统分段保留布局空间")
    func choiceSizes() {
        for selected in [true, false] {
            let row = YilanChoiceRow(title: "拍摄时间", symbol: "calendar", selected: selected, height: 36) {}
                .frame(width: 196)
                .disabled(selected)
                .environment(\.viewerReduceMotion, true)
            #expect(NSHostingView(rootView: row).fittingSize == CGSize(width: 196, height: 36))
            let control = YilanSegments("方向", options: [true, false], selection: .constant(selected)) {
                $0 ? "最早的在前" : "最新的在前"
            }
            .frame(width: 214)
            .disabled(selected)
            .environment(\.viewerReduceMotion, true)
            .environment(\.layoutDirection, .rightToLeft)
            let size = NSHostingView(rootView: control).fittingSize
            #expect(size.width == 214 && size.height >= 32)
        }
    }
}

extension YilanComponentsTests {
    @Test("VA4-24 悬停保持目录标题与路径按钮位置，减弱动态时只改变亮度")
    func albumCover() {
        typealias Pose = YilanAlbumCover.Pose
        for i in 0..<3 {
            let idle = Pose(index: i, expanded: false, reduced: false)
            let open = Pose(index: i, expanded: true, reduced: false)
            #expect(Pose(index: i, expanded: true, reduced: true) == idle)
            if i == 0 {
                #expect(open.y < idle.y && open.x == 0 && open.scale > idle.scale)
            } else {
                #expect(open.x * idle.x > 0 && abs(open.x) > abs(idle.x))
                #expect(abs(open.angle) > abs(idle.angle))
            }
        }
        for active in [false, true] {
            let cover = YilanAlbumCover(items: [], menuOpen: active)
            #expect(NSHostingView(rootView: cover).fittingSize == CGSize(width: 52, height: 34))
        }
    }

    @Test("VA1 中文字标按原比例缩放，16 点时两个字仍有独立笔画", arguments: [16, 22, 28])
    func wordmark(size: Int) throws {
        let mark = YilanWordmark(size: CGFloat(size), language: .simplifiedChinese)
        let renderer = ImageRenderer(content: mark.foregroundStyle(.white))
        renderer.scale = 2
        let pixels = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        #expect(abs(Double(pixels.pixelsWide) - 2.36 * Double(size) * 2) <= 1)
        #expect(pixels.pixelsHigh == size * 2)
        func hasInk(_ fraction: Double) -> Bool {
            let x = Int(fraction * Double(pixels.pixelsWide))
            return (0..<pixels.pixelsHigh).contains { (pixels.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.4 }
        }
        #expect(hasInk(0.24))
        #expect(!hasInk(0.52))
        #expect(hasInk(0.80))
    }
}

extension YilanComponentsTests {
    @Test("窗口失焦或禁用时，主按钮随系统背景恢复可读的前景色")
    func primaryAppearance() {
        #expect(YilanColor.primaryLabel(active: true, enabled: true) == YilanColor.onPrimary)
        #expect(YilanColor.primaryLabel(active: false, enabled: true) == .primary)
        #expect(YilanColor.primaryLabel(active: true, enabled: false) == .primary)
        for role: YilanActionStyle.Role in [.primary, .secondary, .destructive] {
            let button = Button("确认") {}.buttonStyle(YilanActionStyle.confirmation(role))
            let size = NSHostingView(rootView: button.frame(width: 108)).fittingSize
            #expect(size == CGSize(width: 108, height: 32))
        }
    }

    @Test("菜单、分段共享业务值，重名与空选项不以文案或下标回写")
    func choiceContract() {
        final class Values { var value: Int?; var writes = 0 }
        let model = Values()
        let binding = Binding<Int?>(get: { model.value }, set: { model.value = $0; model.writes += 1 })
        let options: [Int?] = [nil, 81, 27]
        let menu = YilanMenuPicker("格式", options: options, selection: binding) { _ in "同名" }
        let segments = YilanSegments("格式", options: options.reversed(), selection: binding) { _ in "同名" }
        _ = NSHostingView(rootView: segments.frame(width: 260)).fittingSize
        #expect(model.writes == 0)
        menu.selection = 27
        #expect(segments.selection == 27 && model.writes == 1)
        segments.selection = nil
        #expect(menu.selection == nil && model.writes == 2)
    }

    @Test("表单组件不保存业务副本，数值舍入和持久化由调用方决定")
    func formContract() {
        final class Values { var seconds = 4.0; var on = false; var name = "照片"; var writes = 0 }
        let model = Values()
        let slider = YilanSlider("隐藏延迟", value: Binding(get: { model.seconds }, set: {
            model.seconds = $0.rounded()
            model.writes += 1
        }), in: 1...10)
        let toggle = YilanSwitch(title: "自动隐藏控件", isOn: Binding(get: { model.on }, set: { model.on = $0 }))
        let field = YilanTextField("输入署名", text: Binding(get: { model.name }, set: { model.name = $0 }))
        _ = NSHostingView(rootView: VStack { slider; toggle; field }.frame(width: 220).disabled(true)).fittingSize
        #expect(model.writes == 0 && !model.on && model.name == "照片")
        slider.value = 4.8
        toggle.isOn = true
        field.text = "海岸"
        #expect(model.seconds == 5 && model.writes == 1 && model.on && model.name == "海岸")
        model.seconds = 8
        #expect(slider.value == 8)
    }

    @Test("通用控件只在组件层选择实现，底片保留专用横向滚动")
    func componentBoundaries() throws {
        let sources = try T5.sources().filter { $0.path.hasPrefix("Views/") && !$0.path.hasPrefix("Views/Components/") }
        #expect(sources.contains { $0.path == "Views/SettingsView.swift" })
        let direct = #"\b(?:TextField|Picker|ProgressView|Slider)\s*\(|\bScrollView\s*(?:\{|\((?!\.horizontal))|\.buttonStyle\(\.borderedProminent\)|\.toggleStyle\(\.(?:switch|checkbox)\)"#
        let matcher = try NSRegularExpression(pattern: direct)
        var problems = [String]()
        for file in sources {
            for (offset, line) in file.lines.enumerated() {
                let code = line.components(separatedBy: "//")[0]
                if matcher.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                    problems.append("\(file.path):\(offset + 1)")
                }
            }
        }
        #expect(problems.isEmpty, "以下业务视图直接选用了底层控件，请先检查能否沿用现有接口。\(problems)")
    }
}
