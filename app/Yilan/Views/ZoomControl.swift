import SwiftUI

/// 顶部缩放控件（设计稿 .zoomt）：[− 38% +]，高 36，和序号同材质；窄窗口时只留百分比（spec E1）
struct ZoomControl: View {
    let state: ZoomState
    /// true：只留百分比，放大 / 缩小进它的菜单
    let percentOnly: Bool
    /// 菜单最上面一行不可点的小字（相机预览图状态下写「相机预览图 · 宽 × 高」，spec C1-10）
    var note: String? = nil
    /// v0.8 标题栏的样子（UI-32，material.css `.zoom-value`）：放大镜 15、百分比、向下箭头，13 号，不带胶囊；
    /// 放大、缩小在它的菜单里
    var titleBar = false
    let onZoom: (ZoomCommand.Action) -> Void
    @State private var showingOptions = false

    var body: some View {
        if titleBar { titleBarBody } else { capsuleBody }
    }

    private var menuContent: some View {
        Group {
            if let note {
                Section(note) { ZoomMenuItems(state: state, includeSteps: true, onZoom: onZoom) }
            } else {
                ZoomMenuItems(state: state, includeSteps: true, onZoom: onZoom)
            }
        }
    }

    private var titleBarBody: some View {
        Menu { menuContent } label: { TitleZoomLabel(percent: state.percent) }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .help(Text("缩放比例"))
            .accessibilityLabel(Text("缩放比例"))
            .accessibilityValue(Text(verbatim: ZoomPercentLabel.text(state.percent)))
    }

    private var capsuleBody: some View {
        HStack(spacing: 0) {
            if !percentOnly {
                ZoomStepButton(symbol: "minus", enabled: state.canZoomOut, help: Shortcuts.help(String(localized: "缩小"), .zoomOut)) { onZoom(.zoomOut) }
            }
            Button { showingOptions.toggle() } label: {
                ZoomPercentLabel(percent: state.percent, minWidth: percentOnly ? 58 : 62, fit: state.isFit)
            }
            .buttonStyle(YilanItemStyle(inset: 0))
            .fixedSize()
            .help(Text("缩放比例"))
            .accessibilityLabel(Text("缩放比例"))
            .accessibilityValue(Text(verbatim: ZoomPercentLabel.text(state.percent)))
            .popover(isPresented: $showingOptions, arrowEdge: .bottom) {
                PhotoZoomOptions(state: state, note: note, showSteps: percentOnly) { action in
                    showingOptions = false
                    onZoom(action)
                }
                .modifier(YilanPopoverBackdrop())
            }
            if !percentOnly {
                ZoomStepButton(symbol: "plus", enabled: state.canZoomIn, help: Shortcuts.help(String(localized: "放大"), .zoomIn)) { onZoom(.zoomIn) }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 36)
        .regularGlass(Capsule())
    }
}

private struct PhotoZoomOptions: View {
    let state: ZoomState
    let note: String?
    let showSteps: Bool
    let onZoom: (ZoomCommand.Action) -> Void
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        VStack(spacing: YilanOptionLayout.spacing) {
            if let note { Text(verbatim: note).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary).padding(6) }
            row(String(localized: "适应窗口"), .fit, state.fitPercent ?? (state.isFit ? state.percent : nil), .zoomFit)
            row(String(localized: "实际大小"), .actualSize, 100, .zoomActual)
            row(String(localized: "两倍大小"), .percent200, 200)
            separator
            if showSteps {
                row(String(localized: "放大"), .zoomIn, nil, .zoomIn).disabled(!state.canZoomIn)
                row(String(localized: "缩小"), .zoomOut, nil, .zoomOut).disabled(!state.canZoomOut)
                separator
            }
            HStack {
                Text("缩放步长").accessibilityHidden(true)
                Spacer(minLength: 6)
                YilanCompactMenu(label: String(localized: "缩放步长"), selection: $settings.photoZoomStep,
                                 options: PhotoZoomStep.allCases.map { ($0, $0.title) })
            }
            .padding(.leading, YilanChoiceLabel.leading).padding(.trailing, YilanChoiceLabel.trailing)
            .frame(height: YilanMetrics.action)
        }
        .font(.system(size: YilanMetrics.labelSize, weight: .medium))
        .padding(YilanOptionLayout.inset)
        .frame(minWidth: 256)
        .fixedSize()
    }

    private var separator: some View {
        YilanDivider().padding(.horizontal, YilanChoiceLabel.leading).frame(height: YilanOptionLayout.separatorHeight)
    }

    private func row(_ title: String, _ action: ZoomCommand.Action, _ amount: Int?, _ shortcut: ShortcutAction? = nil) -> some View {
        let store = KeymapStore.shared
        return YilanChoiceRow(title: title, value: amount.map(ZoomPercentLabel.text),
                              shortcut: shortcut.flatMap { store.keymap.primaryKey(for: $0)?.label(in: store.layout) } ?? "",
                              selected: action == .fit ? state.isFit : !state.isFit && amount == state.percent) { onZoom(action) }
    }
}

/// 标题栏的缩放（material.css `.zoom-value`）：放大镜 #BFC2C5、百分比 13 号中等 #F3F3F4、向下箭头；悬停 fillHover。
/// percent 为 nil 时不写比例，只有放大镜和箭头（打不开的图片，画板 553）；dimmed 时没有悬停的底（VP-53）
struct TitleZoomLabel: View {
    let percent: Int?
    var dimmed = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(red: 0xBF / 255, green: 0xC2 / 255, blue: 0xC5 / 255))
                .padding(.trailing, 1)
            if let percent {
                Text(verbatim: ZoomPercentLabel.text(percent))
                    .font(Look.numbers(.system(size: 13, weight: .medium)))
                    .foregroundStyle(Color(red: 0xF3 / 255, green: 0xF3 / 255, blue: 0xF4 / 255))
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(FolderTitleButton.chevronColor)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous).fill(hovering && !dimmed ? Look.fillHover : .clear))
        .contentShape(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// 标题栏里灰掉的缩放（UI-110、UI-112、UI-114，参数表 toolDisabled）：看视频时写视频现在的比例（适应窗口时是适应的比例，
/// 用菜单或快捷键放大了就是放大后的比例，v0.8 RV-14），打不开时只有放大镜和箭头；
/// 整个透明 32%，点不开菜单，没有悬停的底，悬停提示照样出
struct DisabledTitleZoom: View {
    let percent: Int?

    var body: some View {
        TitleZoomLabel(percent: percent, dimmed: true)
            .fixedSize()
            .opacity(ToolButton.disabledOpacity)
            .help(Text("缩放比例"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("缩放比例"))
            .accessibilityValue(percent.map { Text(verbatim: ZoomPercentLabel.text($0)) } ?? Text(verbatim: ""))
            .accessibilityAddTraits(.isButton)
    }
}

/// 标题栏的缩放显示成哪种（RootView.titleZoom）
enum TitleZoom: Equatable {
    /// 能用：照片
    case active(ZoomState)
    /// 灰的：视频（写实际的比例，放大了也照写，RV-14）、打不开（percent 为 nil）
    case disabled(percent: Int?)

    var state: ZoomState? {
        if case .active(let s) = self { return s }
        return nil
    }

    var isEnabled: Bool { state != nil }

    /// 按当前项算（纯函数，测试用）：图标视图、没有当前项时没有；打不开时灰、不写比例；视频灰、写大图区报上来的实际比例
    /// （`state` 就是 `model.zoomState`，菜单、快捷键放大视频后跟着变，RV-14）；
    /// 照片有缩放状态时能用（临时查看 RAW 换画面那一下 showsActive 为假，不显示，照 v0.7 PR12）
    static func make(grid: Bool, hasCurrent: Bool, failed: Bool, video: Bool, showsActive: Bool, state: ZoomState?) -> TitleZoom? {
        guard !grid, hasCurrent else { return nil }
        if failed { return .disabled(percent: nil) }
        if video { return .disabled(percent: state?.percent) }
        guard showsActive, let state else { return nil }
        return .active(state)
    }
}

/// 缩放菜单里的项（顶部百分比菜单和窄窗口时的 ⋯ 菜单共用）：适应窗口 ⌘9 / 实际大小 ⌘0 / 200%，当前状态打勾
struct ZoomMenuItems: View {
    let state: ZoomState?
    /// 只留百分比或在 ⋯ 菜单里时，加上“放大 ⌘+ / 缩小 ⌘−”
    let includeSteps: Bool
    var stepsFirst = false
    /// 灰的（看视频、打不开时收在 ⋯ 菜单里，UI-110）：每一项都不能点
    var enabled = true
    let onZoom: (ZoomCommand.Action) -> Void
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        if includeSteps && stepsFirst { steps }
        check(fitTitle, on: state?.isFit == true) { onZoom(.fit) }
            .keyboardShortcut(KeymapStore.shared.keymap.keyboardShortcut(for: .zoomFit))
            .disabled(!enabled)
        check(Text("实际大小（100%）"), on: state.map { !$0.isFit && $0.percent == 100 } ?? false) { onZoom(.actualSize) }
            .keyboardShortcut(KeymapStore.shared.keymap.keyboardShortcut(for: .zoomActual))
            .disabled(!enabled)
        check(Text(verbatim: "200%"), on: state.map { !$0.isFit && $0.percent == 200 } ?? false) { onZoom(.percent200) }
            .disabled(!enabled)
        if includeSteps && !stepsFirst {
            Divider()
            steps
        }
        if enabled {
            Divider()
            YilanMenuPicker(String(localized: "缩放步长"), options: PhotoZoomStep.allCases,
                            selection: $settings.photoZoomStep, inline: false) { String(localized: $0.title) }
        }
    }

    private var fitTitle: Text {
        guard let fit = state?.fitPercent else { return Text("适应窗口") }
        return Text("适应窗口（\(ZoomPercentLabel.text(fit))）")
    }

    @ViewBuilder private var steps: some View {
        Button("放大") { onZoom(.zoomIn) }
            .keyboardShortcut(KeymapStore.shared.keymap.keyboardShortcut(for: .zoomIn))
            .disabled(!enabled || !(state?.canZoomIn ?? false))
        Button("缩小") { onZoom(.zoomOut) }
            .keyboardShortcut(KeymapStore.shared.keymap.keyboardShortcut(for: .zoomOut))
            .disabled(!enabled || !(state?.canZoomOut ?? false))
    }

    private func check(_ title: Text, on: Bool, action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in action() })) { title }
    }
}

/// 百分比：等宽字 12，后面一个上下小箭头（设计稿 .zp）
struct ZoomPercentLabel: View {
    let percent: Int
    let minWidth: CGFloat
    var fit = false

    static func text(_ percent: Int) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        HStack(spacing: 4) {
            if fit { Text("适应").font(.system(size: YilanMetrics.labelSize, weight: .medium)) }
            else { Text(verbatim: Self.text(percent)).font(Theme.mono(12)) }
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.6)
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(minWidth: minWidth)
        .frame(height: 28)
        .contentShape(Capsule())
    }
}

/// − / + 按钮：30 × 28，悬停、按下和不可用的样子同其他图标按钮
struct ZoomStepButton: View {
    let symbol: String
    let enabled: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(YilanItemStyle(inset: 0))
        .disabled(!enabled)
        .help(Text(verbatim: help))
    }
}
