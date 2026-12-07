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
