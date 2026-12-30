import SwiftUI

/// 批量删除确认框（设计稿 36、37，spec X3-02、X3-03）：叠放的前三张缩略图加红色数量。
/// 没有「不再询问」：一次删多张始终确认
struct BatchDeleteConfirm: View {
    let request: BatchDeleteRequest
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        BatchConfirmShell(preview: request.preview, count: request.count, tint: .red, title: request.title,
                          notes: request.notes, confirmTitle: request.confirmTitle,
                          onCancel: onCancel, onConfirm: onConfirm) {
            Text(verbatim: request.message.yilanJoined)
                .yilanDialogMessage()
        }
    }
}

/// 送到常用文件夹一次超过 20 项的确认框（v0.7 D4-1，设计稿 463、464，TF-58 至 TF-63）：和批量删除同一个外壳，
/// 数量和默认按钮是玉青（文件没有被删）。正文三行：数量、目标文件夹的完整路径（等宽字）、能不能撤销；受保护的写在下面的说明块里
struct FavoriteTransferConfirm: View {
    let request: FavoriteTransferRequest
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        BatchConfirmShell(preview: request.preview, count: request.count, tint: .primary, title: request.title,
                          notes: request.protectedNote.map { [(symbol: "lock", text: $0)] } ?? [],
                          confirmTitle: request.confirmTitle, onCancel: onCancel, onConfirm: onConfirm) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: request.countLine).yilanDialogMessage()
                pathLine.yilanDialogMessage()
                if let note = request.skippedFolderNote { Text(verbatim: note).yilanDialogMessage() }
                Text(verbatim: request.footLine).yilanDialogMessage()
            }
        }
    }

    /// 「移动到 ~/Pictures/2026 精选」：路径是等宽 11 号白字（设计稿 .mz-path）。
    /// v0.8：目标还没有、确认后才建时路径后面接「（新建）」（FV-59、FV-T35）
    private var pathLine: Text {
        var path = Text(verbatim: request.destinationPath).font(Theme.mono(11, .regular)).foregroundColor(.white)
        if request.isNew {
            path = path + Text(verbatim: String(localized: "（新建）", comment: "常用文件夹确认框第二行：目标还不存在时接在路径后面（FV-59、FV-T35）"))
        }
        return request.mode == .move
            ? Text("移动到 \(path)", comment: "常用文件夹确认框第二行（TF-T16）；%@ 是目标文件夹的完整路径")
            : Text("复制到 \(path)", comment: "常用文件夹确认框第二行（TF-T16）；%@ 是目标文件夹的完整路径")
    }
}

/// 确认框数量的颜色：移到废纸篓用红，其他操作用玉青，和主按钮同色
enum ConfirmTint { case red, primary }

/// 危险 / 普通两种确认框的外壳（v0.7 技术方案第五部分 3.6：从批量删除确认框抽出来）：叠放的缩略图和数量、标题、正文、说明块、两个按钮。
/// 红色是删除（数量和默认按钮红色），玉青是送到常用文件夹
struct BatchConfirmShell<Message: View>: View {
    typealias Tint = ConfirmTint

    let preview: [MediaItem]
    let count: Int
    let tint: Tint
    let title: String
    let notes: [(symbol: String, text: String)]
    let confirmTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder let message: Message

    var body: some View {
        YilanDialog {
            YilanDialogHead(.stack(preview, count: count, tint: tint)) {
                Text(verbatim: title).yilanDialogTitle()
                message
            }
            // 说明（设计稿 330、449、464）：受保护的 → 拆开的 → 两个文件的，几种同时有时各占一行（PR-134）
            if !notes.isEmpty {
                ConfirmNotes(notes: notes)
            }
            YilanDialogActions {
                Button(action: onCancel) { Text("取消") }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(action: onConfirm) { Text(verbatim: confirmTitle) }
                    .buttonStyle(YilanActionStyle.confirmation(tint == .red ? .destructive : .primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 三张叠放（设计稿 .stack）：68 × 46，白边，后两张各歪一点；右上角数量（移到废纸篓用红，其他操作用玉青，和主按钮同色）。
/// 确认框的外壳和 v0.8 用所选项新建文件夹的对话框（NF-32）共用
struct ConfirmStack: View {
    let preview: [MediaItem]
    let count: Int
    let tint: ConfirmTint

    var body: some View {
        ZStack {
            ForEach(Array(preview.enumerated().reversed()), id: \.element.url) { index, item in
                StackThumbnail(item: item)
                    .rotationEffect(.degrees(index == 0 ? 0 : index == 1 ? 7 : -9))
                    .offset(x: index == 0 ? 0 : index == 1 ? 6 : -5, y: index == 0 ? 0 : 2)
            }
        }
        .frame(width: YilanDialogMetrics.photo.width, height: 60)
        .overlay(alignment: .topTrailing) {
            Text(verbatim: Formatting.count(count))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint == .red ? Color.white : YilanColor.onPrimary)
                .padding(.horizontal, 6)
                .frame(minWidth: 20)
                .frame(height: 20)
                .background(Capsule().fill(tint == .red ? YilanColor.actionDestructive : YilanColor.actionPrimary))
                .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 1))
                .offset(x: 2, y: -3)
        }
    }
}

/// 批量操作的进度条（设计稿 40，spec X3-07）：顶部栏下面，转圈、文字、进度、数字和「停止」
struct BatchProgressBar: View {
    let progress: BatchProgress
    let counter: BatchCounter
    let onStop: () -> Void

    var body: some View {
        let done = min(counter.done, progress.total)
        YilanToastBar(trailing: 4) {
            HStack(spacing: 8) {
                YilanToastSpinner()
                Text(verbatim: progress.title)
                    .fixedSize()
                YilanProgressBar(value: Double(done), total: Double(progress.total)).frame(width: 110)
                Text(verbatim: "\(Formatting.count(counter.done)) / \(Formatting.count(progress.total))")
                    .font(Theme.mono(11, .regular))
                    .foregroundStyle(YilanColor.textSecondary)
                    .fixedSize()
            }
            // 任务和进度读成一句，“停止”单独选中（VA5-83）
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: progress.title))
            .accessibilityValue(Text("第 \(done) 项，共 \(progress.total) 项", comment: "进度；第一个 %lld 是第几项，第二个是总数"))
            YilanToastAction(title: String(localized: "停止"), action: onStop)
                .disabled(progress.stopping)
        }
    }
}

/// 批量操作结束后的提示框（设计稿 41、46，spec X3-12、X3-17）：列出没成功的文件和原因
struct BatchReportAlert: View {
    let report: BatchReport
    let onAction: () -> Void
    let onDone: () -> Void

    var body: some View {
        YilanDialog(escape: onDone) {
            YilanDialogHead(.warning, titleOnly: report.message == nil) {
                Text(verbatim: report.title).yilanDialogTitle()
                if let message = report.message { Text(verbatim: message).yilanDialogMessage() }
            }
            YilanDialogList(items: report.rows, more: report.more) { YilanDialogFile(name: $0.item.name, detail: $0.reason) }
            YilanDialogActions {
                Button(action: onAction) { Text(verbatim: report.actionTitle) }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                Button(action: onDone) { Text("好") }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 确认框里的说明（设计稿 330、449）：受保护的、拆开的、两个文件的，放进资料框，几种同时有时各占一行
struct ConfirmNotes: View {
    let notes: [(symbol: String, text: String)]

    var body: some View {
        YilanDialogBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    YilanDialogHint(symbol: note.symbol, text: note.text)
                }
            }
        }
    }
}
