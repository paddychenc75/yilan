import SwiftUI

/// 图标视图底部的信息条（设计稿 .gbar，spec V1-10 至 V1-13）：高 40，代替缩略图栏
struct GridInfoBar: View {
    enum Left: Equatable {
        /// 选中一张：文件名、相机预览图标签
        case file(name: String, tag: String?, tagColors: [TagColor] = [], tagNames: String = "", locked: Bool = false,
                  lockHelp: String? = nil)
        /// 多选、没有选中：粗体的一段加后面的说明
        case summary(title: String, detail: String)
    }

    let left: Left
    /// 右边：尺寸（先让位）、其余（「3.9 MB · HEIF」或「共 86.4 MB」）
    var dims: String? = nil
    var trailing: String = ""
    /// 实况照片的格式段（「实况 · HEIF」）：接在 trailing 后面，前面画实况图标（v0.7 PR-54）
    var liveFormat: String? = nil
    let size: GridSize
    let onSize: (GridSize) -> Void
    /// 黄色「相机预览图」可以点，点了弹出气泡（PV2）
    var previewPopover: PreviewPopoverHook? = nil
    /// 「标签…」面板挂在左边的文字上（TG9-01：图标视图在信息条上方）
    var tagsPanel: TagsPanelHook? = nil

    @State private var leftWidth: CGFloat = 0
    @State private var dimsWidth: CGFloat = 0
    @State private var trailingWidth: CGFloat = 0

    nonisolated static let height: CGFloat = 40
    nonisolated static let sliderBlock: CGFloat = 12 + 8 + 92 + 8 + 16     // 小图标、滑块、大图标

    var body: some View {
        GeometryReader { geo in
            let inner = geo.size.width - 16 - 14
            let plan = GridBarLayout.decide(width: inner, left: leftWidth, dims: dims == nil ? nil : dimsWidth,
                                            trailing: trailing.isEmpty ? nil : trailingWidth)
            ZStack {
                HStack(spacing: 14) {
                    // v0.8 SP-33：底栏不再有星，左边文件名和标记、右边尺寸 · 大小 · 格式
                    leftView(interactive: true)
                        .modifier(TagsPanelAnchor(hook: tagsPanel))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if plan.showDims || plan.showTrailing {
                        HStack(spacing: 6) {
                            if plan.showDims, let dims { mono(dims) }
                            if plan.showDims, plan.showTrailing { mono("·") }
                            if plan.showTrailing { trailingView }
                        }
                        .fixedSize()
                    }
                    Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 16)
                    GridSizeSlider(size: size, onSize: onSize)
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
                ZStack {
                    leftView(interactive: false).fixedSize().measure { leftWidth = $0 }
                    if let dims { mono(dims).fixedSize().measure { dimsWidth = $0 } }
                    trailingView.fixedSize().measure { trailingWidth = $0 }
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: Self.height)
        .regularGlass(Capsule())
    }

    /// 右边「大小 · 格式」；实况照片在格式段前面带实况图标
    private var trailingView: some View {
        HStack(spacing: 0) {
            mono(liveFormat == nil ? trailing : trailing + " · ")
            if let liveFormat {
                Image(systemName: "livephoto").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2).padding(.trailing, 3)
                mono(liveFormat)
            }
        }
    }

    private func mono(_ text: String) -> some View {
        Text(verbatim: text).font(Theme.mono(11, .regular)).foregroundStyle(Theme.text2).lineLimit(1)
    }

    /// interactive 为 false：测量用的那一份，标签不可点、不挂气泡
    @ViewBuilder
    private func leftView(interactive: Bool) -> some View {
        switch left {
        case .file(let name, let tag, let tagColors, let tagNames, let locked, let lockHelp):
            HStack(spacing: 8) {
                Text(verbatim: name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // 小锁 → 色点 → 黄标（spec TG1-07、LK1-03）
                if locked { InfoRowLock(help: lockHelp) }
                if !tagColors.isEmpty { InfoRowTagDots(colors: tagColors, names: tagNames).fixedSize() }
                if let tag {
                    if interactive, let previewPopover { PreviewTagButton(text: tag, hook: previewPopover) } else { PreviewTag(text: tag).fixedSize() }
                }
            }
        case .summary(let title, let detail):
            HStack(spacing: 8) {
                Text(verbatim: title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(verbatim: detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
        }
    }
}

/// 信息条窗口变窄时谁先让位（v0.8 SP-33）：尺寸 → 「大小 · 格式」；文件名和滑块保留
struct GridBarLayout: Equatable {
    var showDims: Bool
    var showTrailing: Bool
    /// 右边一组（文字、分隔线、滑块）占的宽度
    var rightWidth: CGFloat
    var leftWidth: CGFloat

    static let gap: CGFloat = 14
    /// 分隔线加滑块
    static let fixedRight: CGFloat = 1 + gap + GridInfoBar.sliderBlock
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

/// 缩略图大小滑块（spec V5-01）：5 档，拖动时吸附，松手即生效
struct GridSizeSlider: View {
    let size: GridSize
    let onSize: (GridSize) -> Void
    @State private var dragging = false

    private static let track: CGFloat = 92

    var body: some View {
        HStack(spacing: 8) {
            Button { onSize(size.smaller) } label: {
                Image(systemName: "square").font(.system(size: 9, weight: .medium)).frame(width: 12, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(String(localized: "缩小缩略图"), .zoomOut)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 3)
                Capsule().fill(Color.white.opacity(0.75)).frame(width: max(3, Self.track * size.fraction), height: 3)
                Circle().fill(.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: (Self.track - 14) * size.fraction)
            }
            .frame(width: Self.track, height: 20)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let fraction = Double((value.location.x - 7) / (Self.track - 14))
                onSize(GridSize.nearest(fraction: fraction))
            })
            .accessibilityElement()
            .accessibilityLabel(Text("缩略图大小"))
            .accessibilityValue(Text(verbatim: "\(GridSize.allCases.firstIndex(of: size)! + 1) / \(GridSize.allCases.count)"))
            .accessibilityAdjustableAction { direction in
                onSize(direction == .increment ? size.larger : size.smaller)
            }
            Button { onSize(size.larger) } label: {
                Image(systemName: "square").font(.system(size: 12.5, weight: .medium)).frame(width: 16, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(String(localized: "放大缩略图"), .zoomIn)))
        }
        .foregroundStyle(Theme.text2)
        .animation(.easeOut(duration: 0.12), value: size)
    }
}

/// 图标视图里多选、没有选中时的信息面板（spec V10-04、V10-05）：只有标题和两三行汇总
struct GridSummaryPanel: View {
    let title: String
    let lines: [String]
    let totalSize: String
    let onClose: () -> Void
    let onReveal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ForEach(lines, id: \.self) { line in
                        Text(verbatim: line).font(.system(size: 11)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.text2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: Shortcuts.help(String(localized: "关闭信息面板", comment: "信息面板关闭按钮的悬停提示（KC-166）"), .info)))
                .accessibilityLabel(Text("关闭"))
            }
            HStack {
                Text("总大小").font(.system(size: 12)).foregroundStyle(Theme.text2)
                Spacer(minLength: 12)
                Text(verbatim: totalSize).font(Theme.mono(12, .regular)).foregroundStyle(.white)
            }
            Button(action: onReveal) { Label("在访达中显示", systemImage: "folder") }
                .buttonStyle(PanelButtonStyle())
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
        .frame(width: InfoPanel.width)
        .thickGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
