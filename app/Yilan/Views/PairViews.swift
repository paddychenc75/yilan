import SwiftUI

/// 信息面板「这一项的两个文件」一组（v0.7 设计稿 445、446，PR-75 至 PR-78、PR-208）：
/// 每个文件一行（类型小标、文件名、大小），显示的在上；被锁定的那个大小后面有小锁；下面一句说明
struct PairFilesView: View {
    let pair: PairSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(pair.files, id: \.item.url) { PairFileRow(file: $0) }
            }
            PairNote(text: pair.note)
        }
    }
}

/// 一个文件一行（设计稿 .pr-f）：圆角 9，白 7% 底，内边距 7 / 9，间距 8
private struct PairFileRow: View {
    let file: PairSummary.File
    /// 实况照片的小视频：时长（缩略图生成时一起读出来，按文件缓存）
    @State private var duration: Double?

    var body: some View {
        HStack(spacing: 8) {
            // 类型小标（.k）：宽 38，9.5 粗体，圆角 4，白 14% 底
            Text(verbatim: file.label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: 38, height: 15)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.14)))
            // 文件名过长时从中间截断，大小始终写全（PR-77）
            Text(verbatim: file.item.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Text(verbatim: file.item.name))
            if file.locked {
                Image(systemName: "lock")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .accessibilityLabel(Text("已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）"))
            }
            Text(verbatim: sizeText)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.text2)
                .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
        .task(id: file.item) {
            guard file.isVideo else { duration = nil; return }
            duration = ThumbnailStore.shared.cached(file.item)?.duration
            if duration == nil { duration = await ThumbnailStore.shared.thumbnail(for: file.item)?.duration }
        }
    }

    /// 「61.2 MB」；实况小视频「3.2 MB · 2.8 秒」（PR-76）
    private var sizeText: String {
        let size = Formatting.fileSize(file.item.fileSize)
        guard let duration else { return size }
        return "\(size) · \(PairFormatting.seconds(duration))"
    }
}

/// 两个文件的说明、星级不一样的小字（设计稿 .pr-sub：11pt，行高 1.5，白 44%）
struct PairNote: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .lineSpacing(3)
            .foregroundStyle(Theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum PairFormatting {
    /// 实况小视频的时长：一位小数加单位（「2.8 秒」「2.8 s」）
    static func seconds(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let number = value.formatted(.number.precision(.fractionLength(1)).locale(locale))
        return String(localized: "\(number) 秒", comment: "信息面板：实况小视频的时长；%@ 是一位小数的秒数")
    }
}

/// 筛选面板「格式」分区第三行的「实况」「RAW + JPEG」两个胶囊（v0.7 PR-98 至 PR-106）：样子、状态和别的格式胶囊相同
struct PairFilterChips: View {
    /// 出哪几个（模型按开关、当前类型、正在生效的条件定好，「实况」在前）
    let kinds: [GroupKind]
    let counts: [GroupKind: Int]
    let selected: Set<GroupKind>
    let onToggle: (GroupKind) -> Void

    nonisolated static func title(_ kind: GroupKind) -> String {
        switch kind {
        case .livePhoto: String(localized: "实况", comment: "筛选面板「格式」分区第三行的胶囊、按钮摘要：实况照片")
        case .rawPlusJPEG: "RAW + JPEG"
        }
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(kinds, id: \.self) { kind in
                let count = counts[kind] ?? 0
                let on = selected.contains(kind)
                // 数量为 0 的变灰不能点；正在生效的仍然可以点掉（PR-103、PR-106）
                FilterChip(title: Text(verbatim: Self.title(kind)), count: Formatting.count(count),
                           selected: on, enabled: count > 0 || on) { onToggle(kind) }
            }
        }
    }
}

/// 「正在核对… 120 / 800」（PR-24）：批量操作前当场验明超过 0.5 秒时，顶部提示条的位置和样子（玻璃胶囊）；
/// 不会自己消失，核对完收起。数字只让这一行重画（PairCheckProgress 单独观察）
struct PairCheckBanner: View {
    let progress: PairCheckProgress

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)
                .frame(width: 16, height: 16)
            Text("正在核对… \(min(progress.done, progress.total)) / \(progress.total)",
                 comment: "批量操作前当场验明同名文件的进度：已核对的项数 / 要核对的总项数（PR-24）")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .regularGlass(Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// 大图左上角的「实况」标记（v0.7 设计稿 441、442 .pr-live，spec PR-60 至 PR-64）：
/// 高 26 的玻璃胶囊，左 7 右 10，图标 15 +「实况」11.5 粗体，间距 5。
/// 平时玻璃；鼠标停上变亮（灰色渐变）并出提示「播放实况 2.8 秒」；播放中白底黑字，后面接「已放 / 总长」（等宽 11，60%）。
/// 只有点一下才播放，停着不播（PR-61、PR-66）
struct LivePhotoStageBadge: View {
    let player: LivePhotoPlayer
    /// 这一项的小视频（读时长用）
    let video: URL
    let onTap: () -> Void
    @State private var hovering = ShotHooks.live == "hover"

    var body: some View {
        let playing = player.playing != nil
        let duration = player.durationURL == video ? player.duration : nil
        HStack(spacing: 5) {
            Image(systemName: "livephoto")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 15, height: 15)
            Text(String(localized: "stage.live", defaultValue: "实况", comment: "大图左上角的实况标记（英文 LIVE，PR-60）"))
                .font(.system(size: 11.5, weight: .semibold))
            if playing {
                Text(verbatim: LiveBadgeText.progress(elapsed: player.elapsed, total: duration))
                    .font(Theme.mono(11, .medium))
                    .opacity(0.6)
                    .padding(.leading, 2)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(playing ? Color(white: 0.067) : .white)
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, 7)
        .padding(.trailing, 10)
        .frame(height: 26)
        .background { background(playing: playing) }
        .contentShape(Capsule())
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        // 玻璃提示「播放实况 2.8 秒」（设计稿 442：标记下方 8、左缘对齐，秒数灰色）；播放中不出
        .glassTip(LiveBadgeText.tip(duration: duration), shown: hovering && !playing, alignment: .leading)
        .task(id: video) { await player.loadDuration(for: video) }
    }

    @ViewBuilder
    private func background(playing: Bool) -> some View {
        if playing {
            Capsule().fill(Color.white.opacity(0.94))
        } else if hovering {
            // 设计稿 .pr-live.hov：rgba(104,104,112,.78) → rgba(70,70,76,.8)
            Capsule().fill(LinearGradient(colors: [Color(red: 104 / 255, green: 104 / 255, blue: 112 / 255).opacity(0.78),
                                                   Color(red: 70 / 255, green: 70 / 255, blue: 76 / 255).opacity(0.8)],
                                          startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        } else {
            Color.clear.regularGlass(Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
    }
}

/// 标记上的字（纯函数，测试用）
enum LiveBadgeText {
    /// 播放中的「1.2 / 2.8」：秒，一位小数；总长还没读到时只写已放
    static func progress(elapsed: Double, total: Double?, locale: Locale = .autoupdatingCurrent) -> String {
        let fmt = { (v: Double) in v.formatted(.number.precision(.fractionLength(1)).locale(locale)) }
        guard let total else { return fmt(elapsed) }
        return "\(fmt(min(elapsed, total))) / \(fmt(total))"
    }

    /// 玻璃悬停提示的两段：「播放实况」+ 灰色的「2.8 秒」；时长没读到时只有「播放实况」（PR-61、设计稿 442）
    static func tip(duration: Double?, locale: Locale = .autoupdatingCurrent) -> GlassTipContent {
        GlassTipContent(title: String(localized: "播放实况", comment: "大图实况标记的悬停提示（PR-61）"),
                        detail: duration.map { PairFormatting.seconds($0, locale: locale) })
    }

    /// 悬停提示的整句：「播放实况 2.8 秒」；时长没读到时只写「播放实况」（PR-61）
    static func help(duration: Double?, locale: Locale = .autoupdatingCurrent) -> String {
        let title = String(localized: "播放实况", comment: "大图实况标记的悬停提示（PR-61）")
        guard let duration else { return title }
        return "\(title) \(PairFormatting.seconds(duration, locale: locale))"
    }
}

/// 把「实况」标记摆到照片的左上角（PR-60、PR-70）。照片的显示区域在 LivePhotoPlayer.photoFrame 里，
/// 只有这一层观察它：拖动、缩放时不让整个窗口重算
struct LivePhotoPlacement<Content: View>: View {
    let player: LivePhotoPlayer
    /// 大图区去掉顶部按钮那一条后的可见区域
    let visible: CGRect
    @ViewBuilder let content: Content

    var body: some View {
        if let photo = player.photoFrame {
            let origin = LiveBadgeGeometry.origin(photo: photo, visible: visible)
            content
                .offset(x: origin.x, y: origin.y)
        }
    }
}
