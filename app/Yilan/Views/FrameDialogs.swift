import AppKit
import SwiftUI

/// 这张照片只有相机预览图可用时先问一句（FR1-10 至 12）。Esc 由窗口按“取消”或“退出加框”处理，回车等于“使用预览图”
struct FramePreviewConsent: View {
    let source: FrameSource
    /// 第几项、共几项；只选了一张时不写
    let position: Int
    let total: Int
    /// 后面还有没读的 RAW
    let offersRest: Bool
    let cancel: () -> Void
    /// 用不用预览图，后面的要不要也这样
    let decide: (_ use: Bool, _ rest: Bool) -> Void
    @State private var rest = false

    private var multiple: Bool { total > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            YilanDialogHead(.image(source.thumbnail.image)) {
                Text("这张只能用相机预览图").yilanDialogTitle()
                Text(verbatim: message).yilanDialogMessage()
            }
            YilanDialogBox {
                Text(verbatim: source.name)
                    .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                    .foregroundStyle(YilanColor.textPrimary)
                    .lineLimit(1).truncationMode(.middle).help(Text(verbatim: source.name))
                HStack(spacing: 10) {
                    Text("预览图 \("\(Int(source.size.width)) × \(Int(source.size.height))")", comment: "相框：预览图的尺寸")
                    Spacer(minLength: 0)
                    if multiple { Text("第 \(position) 项，共 \(total) 项", comment: "进度；第一个 %lld 是第几项，第二个是总数") }
                }
                .font(.system(size: YilanMetrics.captionSize)).monospacedDigit()
                .foregroundStyle(YilanColor.textSecondary)
                .padding(.top, 2)
            }
            if multiple && offersRest {
                Toggle(isOn: $rest) { Text("后面的也这样处理") }
                    .toggleStyle(YilanCheckboxStyle(compact: true))
                    .padding(.top, 12)
            }
            YilanDialogActions {
                if multiple { Button("退出加框", action: cancel).buttonStyle(YilanActionStyle.confirmation(.secondary)) }
            } content: {
                if multiple {
                    Button("跳过这张") { decide(false, rest) }.buttonStyle(YilanActionStyle.confirmation(.secondary))
                } else {
                    Button("取消", action: cancel).buttonStyle(YilanActionStyle.confirmation(.secondary))
                }
                Button("使用预览图") { decide(true, rest) }.buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .modifier(YilanDialogCard())
    }

    private var message: String {
        let why = String(localized: "macOS 还读不了这张 RAW，只能用相机存在文件里的预览图加框。导出后，细节可能比原片少。")
        return multiple ? (why + "\n" + String(localized: "跳过这张，其他照片照常加框。")).yilanJoined : why
    }
}

/// 读取、检查和导出时的进度框（FR1-13、14）。不到 0.5 秒就做完的不显示
struct FrameWorkDialog: View {
    let session: FrameSession
    let stop: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.clear
            if shown {
                let writing = session.step == .writing
                let reading = session.step == .preparing
                YilanWorkDialog(title: title, detail: detail, progress: reading ? nil : (session.progress, session.total),
                                photo: reading ? nil : session.working?.thumbnail.image,
                                file: reading ? nil : session.working?.name,
                                stop: writing ? String(localized: "停止") : String(localized: "取消"),
                                stopping: session.stopping, onStop: stop)
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { shown = true }
        }
    }

    private var title: String {
        switch session.step {
        case .preparing: String(localized: "正在读取照片…")
        case .writing: session.stopping ? String(localized: "正在停止…") : String(localized: "正在导出副本…")
        default: String(localized: "正在检查副本…")
        }
    }

    private var detail: String? {
        switch session.step {
        case .preparing: String(localized: "读完就进入相框编辑。")
        case .writing: session.stopping ? String(localized: "已导出的会保留。") : String(localized: "停下来的话，已导出的会保留。")
        default: nil
        }
    }
}

/// 导出结果（FR1-15）：标题写导出了几项，没成功的排在最前面
struct FrameReportDialog: View {
    let session: FrameSession
    let items: [MediaItem]
    let chooseFolder: () -> Void
    let done: () -> Void

    var body: some View {
        let unfinished = !session.failed.isEmpty || !session.cancelled.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            YilanDialogHead(session.failed.isEmpty && !session.saved.isEmpty ? .icon("checkmark.circle") : .warning,
                            titleOnly: message == nil) {
                Text(verbatim: Self.title(saved: session.saved.count, failed: session.failed.count)).yilanDialogTitle()
                if let message { message.yilanDialogMessage().help(Text(verbatim: session.destination?.path ?? "")) }
            }
            if unfinished {
                YilanDialogBox {
                    if session.destinationFull {
                        YilanDialogHint(symbol: "exclamationmark.circle",
                                        text: String(localized: "磁盘空间不足。请释放空间或更换文件夹后重试，已导出的副本会保留。"))
                            .padding(.bottom, 10)
                    }
                    HStack(spacing: 8) {
                        if let folder = session.destination { Button("重试") { session.write(in: folder) } }
                        Button("更换文件夹重试", action: chooseFolder)
                    }
                    .buttonStyle(YilanActionStyle.hint(.secondary))
                    .padding(.leading, session.destinationFull ? 21 : 0)
                }
            }
            FrameResultList(session: session, items: items, follows: unfinished)
            YilanDialogActions {
                if session.current != nil {
                    Button("继续编辑") { session.step = .editing }.buttonStyle(YilanActionStyle.confirmation(.secondary))
                }
            } content: {
                Button("完成", action: done).buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .modifier(YilanDialogCard())
    }

    static func title(saved: Int, failed: Int) -> String {
        if saved == 0 && failed == 0 { return String(localized: "没有导出副本") }
        return failed == 0 ? String(localized: "导出了 \(saved) 项") : String(localized: "导出了 \(saved) 项，\(failed) 项没成功")
    }

    /// 跳过、取消的数量和副本位置，是 0 的不写
    private var message: Text? {
        var parts: [String] = []
        if session.skippedCount > 0 {
            parts.append(session.saved.isEmpty && session.failed.isEmpty
                ? String(localized: "跳过了 \(session.skippedCount) 项。") : String(localized: "另外跳过 \(session.skippedCount) 项。"))
        }
        if !session.cancelled.isEmpty { parts.append(String(localized: "取消了 \(session.cancelled.count) 项。")) }
        let counts = parts.joined(separator: "\n").yilanJoined
        guard !session.saved.isEmpty, let folder = session.destination else { return counts.isEmpty ? nil : Text(verbatim: counts) }
        let path = Text(verbatim: (folder.path as NSString).abbreviatingWithTildeInPath)
            .font(Theme.mono(11, .regular)).foregroundColor(YilanColor.textPrimary)
        let place = Text("副本在 \(path)", comment: "相框导出结果；%@ 是文件夹路径")
        guard !counts.isEmpty else { return place }
        return Text(verbatim: counts + (counts.last?.isASCII == true ? " " : "")) + place
    }
}

/// 结果和导出前的清单：没成功的、取消的在最前，然后是已导出的、跳过的和文件夹。
/// 点已导出的在访达里显示，点没成功的回去改
struct FrameResultList: View {
    struct Row {
        enum Kind { case bad, saved, skipped }
        let kind: Kind
        let name: String
        var reason: String?
        var item: URL?
        var file: URL?
    }

    let session: FrameSession
    let items: [MediaItem]
    var follows = false

    var body: some View {
        let rows = Self.rows(session, items: items)
        if !rows.isEmpty {
            YilanDialogList(items: rows, follows: follows) { row in
                switch row.kind {
                case .skipped: YilanDialogFile(name: row.name, detail: row.reason, symbol: "minus.circle", dimmed: true)
                case .saved:
                    Button { if let file = row.file { NSWorkspace.shared.activateFileViewerSelecting([file]) } } label: {
                        YilanDialogFile(name: row.name, symbol: "checkmark.circle", tint: YilanColor.link).contentShape(Rectangle())
                    }
                    .buttonStyle(YilanItemStyle(inset: 0, radius: 5))
                    .accessibilityHint(Text("在访达中显示"))
                case .bad:
                    Button { edit(row) } label: {
                        YilanDialogFile(name: row.name, detail: row.reason, symbol: "exclamationmark.circle", tint: .orange, warns: true)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(YilanItemStyle(inset: 0, radius: 5))
                    .accessibilityHint(Text("继续编辑"))
                }
            }
        }
    }

    private func edit(_ row: Row) {
        guard let i = session.sources.firstIndex(where: { $0.id == row.item }) else { return }
        session.index = i
        session.step = .editing
    }

    static func rows(_ session: FrameSession, items: [MediaItem]) -> [Row] {
        var bad: [Row] = [], cancelled: [Row] = [], saved: [Row] = [], skipped: [Row] = []
        for item in items {
            let id = item.id
            if let file = session.saved[id] {
                saved.append(Row(kind: .saved, name: file.lastPathComponent, item: id, file: file))
            } else if let reason = session.skipped[id] {
                skipped.append(Row(kind: .skipped, name: item.name, reason: reason, item: id))
            } else if let reason = session.problems[id] ?? session.failed[id] {
                bad.append(Row(kind: .bad, name: item.name, reason: reason, item: id))
            } else if session.cancelled.contains(id) {
                cancelled.append(Row(kind: .bad, name: item.name, reason: String(localized: "已取消"), item: id))
            }
        }
        skipped += session.skippedFolders.map { Row(kind: .skipped, name: $0.name, reason: $0.reason) }
        return bad + cancelled + saved + skipped
    }
}
