import SwiftUI

/// 顶部缩放控件（设计稿 .zoomt）：[− 38% +]，高 36，和序号同材质；窄窗口时只留百分比（spec E1）
struct ZoomControl: View {
    let state: ZoomState
    /// true：只留百分比，放大 / 缩小进它的菜单
    let percentOnly: Bool
    /// 菜单最上面一行不可点的小字（相机预览图状态下写「相机预览图 · 宽 × 高」，spec C1-10）
    var note: String? = nil
    /// v0.8 标题栏的样子（UI-32，material.css `.zoom-value`）：放大镜 15、百分比、向下箭头，13 号，不带胶囊；
    /// 放大、缩小在它的菜单里。编辑的顶部栏照旧用玻璃胶囊
    var titleBar = false
    let onZoom: (ZoomCommand.Action) -> Void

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
            Menu {
                if let note {
                    Section(note) { ZoomMenuItems(state: state, includeSteps: percentOnly, onZoom: onZoom) }
                } else {
                    ZoomMenuItems(state: state, includeSteps: percentOnly, onZoom: onZoom)
                }
            } label: {
                ZoomPercentLabel(percent: state.percent, minWidth: percentOnly ? 58 : 62)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .help(Text("缩放比例"))
            .accessibilityLabel(Text("缩放比例"))
            .accessibilityValue(Text(verbatim: ZoomPercentLabel.text(state.percent)))
            if !percentOnly {
                ZoomStepButton(symbol: "plus", enabled: state.canZoomIn, help: Shortcuts.help(String(localized: "放大"), .zoomIn)) { onZoom(.zoomIn) }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 36)
        .regularGlass(Capsule())
    }
}

/// 标题栏的缩放（material.css `.zoom-value`）：放大镜 #BFC2C5、百分比 13 号中等 #F3F3F4、向下箭头；悬停 fillHover
struct TitleZoomLabel: View {
    let percent: Int
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(red: 0xBF / 255, green: 0xC2 / 255, blue: 0xC5 / 255))
                .padding(.trailing, 1)
            Text(verbatim: ZoomPercentLabel.text(percent))
                .font(Look.numbers(.system(size: 13, weight: .medium)))
                .foregroundStyle(Color(red: 0xF3 / 255, green: 0xF3 / 255, blue: 0xF4 / 255))
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(FolderTitleButton.chevronColor)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous).fill(hovering ? Look.fillHover : .clear))
        .contentShape(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous))
        .onHover { hovering = $0 }
    }
}

/// 缩放菜单里的项（顶部百分比菜单和窄窗口时的 ⋯ 菜单共用）：适应窗口 ⌘9 / 实际大小 ⌘0 / 200%，当前状态打勾
struct ZoomMenuItems: View {
    let state: ZoomState?
    /// 只留百分比或在 ⋯ 菜单里时，加上“放大 ⌘+ / 缩小 ⌘−”
    let includeSteps: Bool
    var stepsFirst = false
    let onZoom: (ZoomCommand.Action) -> Void

    var body: some View {
        if includeSteps && stepsFirst { steps }
        check(Text("适应窗口"), on: state?.isFit == true) { onZoom(.fit) }
            .keyboardShortcut("9")
        check(Text("实际大小"), on: state.map { !$0.isFit && $0.percent == 100 } ?? false) { onZoom(.actualSize) }
            .keyboardShortcut("0")
        check(Text(verbatim: "200%"), on: state.map { !$0.isFit && $0.percent == 200 } ?? false) { onZoom(.percent200) }
        if includeSteps && !stepsFirst {
            Divider()
            steps
        }
    }

    @ViewBuilder private var steps: some View {
        Button("放大") { onZoom(.zoomIn) }
            .keyboardShortcut("+")
            .disabled(!(state?.canZoomIn ?? false))
        Button("缩小") { onZoom(.zoomOut) }
            .keyboardShortcut("-")
            .disabled(!(state?.canZoomOut ?? false))
    }

    private func check(_ title: Text, on: Bool, action: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in action() })) { title }
    }
}

/// 百分比：等宽字 12，后面一个上下小箭头（设计稿 .zp）
struct ZoomPercentLabel: View {
    let percent: Int
    let minWidth: CGFloat
    @State private var hovering = false

    static func text(_ percent: Int) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: Self.text(percent)).font(Theme.mono(12))
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .opacity(0.6)
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(minWidth: minWidth)
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(hovering ? 0.16 : 0)))
        .contentShape(Capsule())
        .onHover { hovering = $0 }
    }
}

/// − / + 按钮：30 × 28，悬停白 16%，按下白 28% 并缩到 0.94，不可用 30%
struct ZoomStepButton: View {
    let symbol: String
    let enabled: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 28)
                .background(Capsule().fill(Color.white.opacity(hovering && enabled ? 0.16 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(ZoomStepStyle())
        .onHover { hovering = $0 }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .help(Text(verbatim: help))
    }
}

private struct ZoomStepStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.12 : 0)))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}
