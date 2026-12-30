import SwiftUI

/// 一项动到一半又放不回去的提示框（设计稿 449「放不回去时：说明每个文件在哪」，spec PR-119 至 PR-121）：
/// 黄色警告图标，标题、正文（「两个文件都还在，没有丢失。」加粗），逐个文件写明现在在哪；
/// 次要按钮「打开废纸篓」/「在访达中显示」按了不关框，“好”（回车、Esc 都是它）
struct StrandedAlertView: View {
    let alert: OpSummary.Stranded
    let onAction: () -> Void
    let onDone: () -> Void

    var body: some View {
        YilanDialog(escape: onDone) {
            YilanDialogHead(.warning) {
                Text(verbatim: alert.title).yilanDialogTitle()
                (Text(verbatim: alert.message + (alert.message.hasSuffix("。") ? "" : " ")).foregroundStyle(YilanColor.textSecondary)
                    + Text(verbatim: alert.emphasis).fontWeight(.semibold).foregroundStyle(YilanColor.textPrimary))
                    .yilanDialogMessage()
            }
            YilanDialogList(items: alert.rows) { PlaceRow(name: $0.name, place: $0.place) }
            YilanDialogActions {
                Button(action: onAction) { Text(verbatim: alert.actionTitle) }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                Button(action: onDone) { Text("好") }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// 这一版新增的多项提示框（PR-123、PR-308、没能删掉的副本）：样子同 0.6 的结束提示框，每行两行字（文件名 + 现在在哪），
/// 前 5 行 +「还有 N 个」
struct ItemListReportAlert: View {
    let report: ItemListReport
    let onAction: () -> Void
    let onDone: () -> Void

    var body: some View {
        YilanDialog(escape: onDone) {
            YilanDialogHead(.warning) {
                Text(verbatim: report.title).yilanDialogTitle()
                (Text(verbatim: report.message + (report.emphasis == nil || report.message.hasSuffix("。") ? "" : " "))
                    .foregroundStyle(YilanColor.textSecondary)
                    + Text(verbatim: report.emphasis ?? "").fontWeight(.semibold).foregroundStyle(YilanColor.textPrimary))
                    .yilanDialogMessage()
            }
            YilanDialogList(items: report.rows, more: report.more) { PlaceRow(name: $0.name, place: $0.detail) }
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

/// 清单里两行的一条：文件名，下面写现在在哪，最多两行
private struct PlaceRow: View {
    let name: String
    let place: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
                .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                .foregroundStyle(YilanColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Text(verbatim: name))
            Text(verbatim: place)
                .font(.system(size: YilanMetrics.captionSize))
                .foregroundStyle(YilanColor.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .help(Text(verbatim: place))
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
