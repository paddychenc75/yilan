import SwiftUI

/// 图标视图底部的信息条（spec V1-10 至 V1-13）：高 40，代替缩略图栏。
/// v0.8 第二轮（UI-73、VP-35，画板 543）：不带玻璃，顶上一条 separator，线下空 6；
/// 只选中一项时是文件信息行（和缩略图栏上的是同一个 MetaLine，排法同 UI-54）；
/// 没选中、多选时左边“文件夹 · N 项”（UI-T13），多选时右边“合计 X”（UI-T14）；最右边是格子大小滑杆
struct GridInfoBar: View {
    enum Left: Equatable {
        /// 选中一张：文件信息行（文件名、小锁、色点、黄标；尺寸 · 大小 · 格式）
        case file(DockMeta)
        /// 没选中、多选：“02 海岸 · 22 项”
        case summary(text: String)
    }

    let left: Left
    /// 右边：多选时的“合计 X”；其余为空
    var trailing: String = ""
    let size: GridSize
    let onSize: (GridSize) -> Void
    /// 黄色「相机预览图」可以点，点了弹出气泡（PV2）
    var previewPopover: PreviewPopoverHook? = nil
    /// 「标签…」面板挂在左边的文字上（TG9-01：图标视图在信息条上方）
    var tagsPanel: TagsPanelHook? = nil

    @State private var leftWidth: CGFloat = 0
    @State private var trailingWidth: CGFloat = 0
    @Environment(\.displayScale) private var displayScale

    nonisolated static let height: CGFloat = 40
    /// 滑杆一组：小图标 12、间隔、滑杆 82、间隔、大图标 18（material.css `.gridfoot`）
    nonisolated static let sliderBlock: CGFloat = 12 + GridBarLayout.gap + GridSizeSlider.track + GridBarLayout.gap + 18
    /// 左右留 7（`.gridfoot{padding-inline:7px}`）
    nonisolated static let sidePadding: CGFloat = 7

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Look.separator).frame(height: Look.hairline(displayScale))
            GeometryReader { geo in
                let inner = geo.size.width - Self.sidePadding * 2
                let plan = GridBarLayout.decide(width: inner, left: leftWidth, dims: nil,
                                                trailing: trailing.isEmpty ? nil : trailingWidth)
                ZStack {
                    HStack(spacing: GridBarLayout.gap) {
                        leftView
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if plan.showTrailing {
                            text(trailing, color: Look.gridBarSecondary).fixedSize()
                        }
                        Rectangle().fill(Look.toolbarDivider)
                            .frame(width: Look.toolbarDividerSize.width, height: Look.toolbarDividerSize.height)
                            .padding(.horizontal, GridBarLayout.dividerMargin)
                        GridSizeSlider(size: size, onSize: onSize)
                    }
                    .padding(.horizontal, Self.sidePadding)
                    ZStack {
                        if case .summary(let t) = left { text(t, color: Look.gridBarText).fixedSize().measure { leftWidth = $0 } }
                        text(trailing, color: Look.gridBarSecondary).fixedSize().measure { trailingWidth = $0 }
                    }
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(.top, Look.gridBarTopPadding)
        }
        .frame(height: Self.height)
    }

    @ViewBuilder
    private var leftView: some View {
        switch left {
        case .file(let meta):
            MetaLine(meta: meta, previewPopover: previewPopover, tagsPanel: tagsPanel)
        case .summary(let t):
            text(t, color: Look.gridBarText)
                .truncationMode(.middle)
                .modifier(TagsPanelAnchor(hook: tagsPanel))
        }
    }

    /// 左边主文字 12 号中等 #E9EAEC；右边次要文字 12 号常规 #B7B8BB（style.css `.details`、`.details>span+span`）
    private func text(_ value: String, color: Color) -> some View {
        Text(verbatim: value)
            .font(Look.numbers(.system(size: 12, weight: color == Look.gridBarSecondary ? .regular : .medium)))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

/// 信息条窗口变窄时谁先让位（v0.8 SP-33）：尺寸 → 「大小 · 格式」；文件名和滑块保留
struct GridBarLayout: Equatable {
    var showDims: Bool
    var showTrailing: Bool
    /// 右边一组（文字、分隔线、滑块）占的宽度
    var rightWidth: CGFloat
    var leftWidth: CGFloat

    /// 各段之间 9（style.css `.gridfoot{gap:9px}`）
    static let gap: CGFloat = 9
    /// 分隔线左右再各留 6（设计稿底栏的竖线 `margin:0 6px`）：加上间隔 9，离文字 15、离小格子图标 15
    static let dividerMargin: CGFloat = 6
    /// 分隔线加滑块
    static let fixedRight: CGFloat = dividerMargin + 1 + dividerMargin + gap + GridInfoBar.sliderBlock
    /// 左边文件名至少留这么宽
    static let minLeft: CGFloat = 90

    static func decide(width: CGFloat, left: CGFloat, dims: CGFloat?, trailing: CGFloat?) -> GridBarLayout {
        func right(_ d: Bool, _ t: Bool) -> CGFloat {
            var w = fixedRight
            var text: CGFloat = 0
            if d, let dims { text += dims }
            if t, let trailing { text += trailing }
            if d, t, dims != nil, trailing != nil { text += 6 + 6 + 4 }
            if text > 0 { w += text + gap }
            return w
        }
        let need = min(left, 220)       // 文件名很长时截断，不为它挤掉别的
        func fits(_ d: Bool, _ t: Bool) -> Bool {
            max(min(need, minLeft), 40) + gap + right(d, t) <= width
        }
        let options: [(Bool, Bool)] = [(true, true), (false, true)]
        for (d, t) in options where fits(d && dims != nil, t && trailing != nil) {
            return GridBarLayout(showDims: d && dims != nil, showTrailing: t && trailing != nil,
                                 rightWidth: right(d, t), leftWidth: left)
        }
        return GridBarLayout(showDims: false, showTrailing: false, rightWidth: right(false, false), leftWidth: left)
    }
}

/// 缩略图大小滑块（spec V5-01）：5 档，拖动时吸附，松手即生效。
/// v0.8 第二轮（VP-35，material.css `.gridfoot input`）：两头是小、大两个格子图标；槽 3 高、宽 82，圆点 12
struct GridSizeSlider: View {
    let size: GridSize
    let onSize: (GridSize) -> Void

    nonisolated static let track: CGFloat = 82
    private static let knob: CGFloat = 12

    var body: some View {
        HStack(spacing: GridBarLayout.gap) {
            Button { onSize(size.smaller) } label: {
                Image(systemName: "square.grid.3x3.fill").font(.system(size: 10)).frame(width: 12, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(String(localized: "缩小缩略图"), .zoomOut)))
            .accessibilityLabel(Text("缩小缩略图"))
            ZStack(alignment: .leading) {
                Capsule().fill(Look.gridSliderTrack).frame(height: 3)
                Capsule().fill(Look.gridSliderFill).frame(width: max(3, Self.track * size.fraction), height: 3)
                Circle().fill(Look.gridSliderKnob)
                    .frame(width: Self.knob, height: Self.knob)
                    .lookShadow([Look.gridSliderKnobShadow], in: Circle())
                    .offset(x: (Self.track - Self.knob) * size.fraction)
            }
            .frame(width: Self.track, height: 20)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let fraction = Double((value.location.x - Self.knob / 2) / (Self.track - Self.knob))
                onSize(GridSize.nearest(fraction: fraction))
            })
            .accessibilityElement()
            .accessibilityLabel(Text("缩略图大小"))
            .accessibilityValue(Text(verbatim: "\(GridSize.allCases.firstIndex(of: size)! + 1) / \(GridSize.allCases.count)"))
            .accessibilityAdjustableAction { direction in
                onSize(direction == .increment ? size.larger : size.smaller)
            }
            Button { onSize(size.larger) } label: {
                Image(systemName: "square.grid.3x3.fill").font(.system(size: 15)).frame(width: 18, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(String(localized: "放大缩略图"), .zoomIn)))
            .accessibilityLabel(Text("放大缩略图"))
        }
        .foregroundStyle(Look.gridBarIcon)
        .animation(.easeOut(duration: 0.12), value: size)
    }
}

/// 图标视图里多选、没有选中时的信息面板（spec V10-04、V10-05）：只有标题和两三行汇总。
/// v0.8 第二轮：外框同信息面板（VP-32：glassStroke、glassSheen、shadowPanel，圆角 18），线用 separator，按钮用次按钮；
/// 多选时标题写“所选项目”（UI-T11），下面一行“已选 N 项 · 构成”
struct GridSummaryPanel: View {
    let title: String
    let lines: [String]
    let totalSize: String
    let onClose: () -> Void
    let onReveal: () -> Void
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title)
                        .font(.system(size: 16, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ForEach(lines, id: \.self) { line in
                        Text(verbatim: line).font(.system(size: 11.5)).foregroundStyle(Look.labelSecondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Look.labelSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Look.fillHover))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: Shortcuts.help(String(localized: "关闭信息面板", comment: "信息面板关闭按钮的悬停提示（KC-166）"), .info)))
                .accessibilityLabel(Text("关闭"))
            }
            Rectangle().fill(Look.separator).frame(height: Look.hairline(displayScale))
            HStack {
                Text("总大小").font(.system(size: 12)).foregroundStyle(Look.labelSecondary)
                Spacer(minLength: 12)
                Text(verbatim: totalSize).font(Look.numbers(.system(size: 12, weight: .medium))).foregroundStyle(.white)
            }
            Button(action: onReveal) { Label("在访达中显示", systemImage: "folder").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle(height: 32))
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
        .frame(width: InfoPanel.width)
        .stateGlass(RoundedRectangle(cornerRadius: Look.summaryPanelRadius, style: .continuous), tint: Look.summaryPanelTint,
                    shadow: Look.shadowPanel)
    }
}
