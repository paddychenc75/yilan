import SwiftUI

/// 一项动到一半又放不回去的提示框（设计稿 449「放不回去时：说明每个文件在哪」，spec PR-119 至 PR-121）：
/// 宽 360，黄色警告图标，标题、正文（「两个文件都还在，没有丢失。」加粗），逐个文件写明现在在哪；
/// 次要按钮「打开废纸篓」/「在访达中显示」按了不关框，蓝色「好」（回车、Esc 都是它）
struct StrandedAlertView: View {
    let alert: OpSummary.Stranded
    let onAction: () -> Void
    let onDone: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 8) {
                WarningBadge()
                Text(verbatim: alert.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                (Text(verbatim: alert.message + (alert.message.hasSuffix("。") ? "" : " ")).foregroundStyle(Theme.text2)
                    + Text(verbatim: alert.emphasis).fontWeight(.semibold).foregroundStyle(.white))
                    .font(.system(size: 12))
                    .lineSpacing(12 * 0.45)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 6) {
                    ForEach(Array(alert.rows.enumerated()), id: \.offset) { _, row in
                        PlaceRow(name: row.name, place: row.place)
                    }
                }
                .padding(.top, 8)
                HStack(spacing: 10) {
                    Button(action: onAction) { Text(verbatim: alert.actionTitle) }
                        .buttonStyle(AlertButtonStyle(destructive: false))
                    Button(action: onDone) { Text("好") }
                        .buttonStyle(AlertButtonStyle(destructive: false, prominent: true, accent: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 12)
                // Esc 也等于「好」
                Button("", action: onDone).keyboardShortcut(.cancelAction).frame(width: 0, height: 0).opacity(0)
            }
            .padding(EdgeInsets(top: 22, leading: 20, bottom: 18, trailing: 20))
            .frame(width: 360)
            .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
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
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 8) {
                WarningBadge()
                Text(verbatim: report.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                (Text(verbatim: report.message + (report.emphasis == nil || report.message.hasSuffix("。") ? "" : " "))
                    .foregroundStyle(Theme.text2)
                    + Text(verbatim: report.emphasis ?? "").fontWeight(.semibold).foregroundStyle(.white))
                    .font(.system(size: 12))
                    .lineSpacing(12 * 0.45)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 6) {
                    ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                        PlaceRow(name: row.name, place: row.detail)
                    }
                    if report.more > 0 {
                        Text("还有 \(report.more) 个", comment: "提示框里没列出来的文件数；%lld 是数量")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                    }
                }
                .padding(.top, 8)
                HStack(spacing: 10) {
                    Button(action: onAction) { Text(verbatim: report.actionTitle) }
                        .buttonStyle(AlertButtonStyle(destructive: false))
                    Button(action: onDone) { Text("好") }
                        .buttonStyle(AlertButtonStyle(destructive: false, prominent: true, accent: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 12)
                Button("", action: onDone).keyboardShortcut(.cancelAction).frame(width: 0, height: 0).opacity(0)
            }
            .padding(EdgeInsets(top: 22, leading: 20, bottom: 18, trailing: 20))
            .frame(width: 360)
            .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// 黄色警告图标：圆形浅底（设计稿 449）
private struct WarningBadge: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle")
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(Theme.yellow)
            .frame(width: 52, height: 52)
            .background(Circle().fill(Theme.yellow.opacity(0.16)))
    }
}

/// 一个文件一行（设计稿 449）：等宽文件名 12 + 下面 11.5 的位置，黑 22% 底、圆角 9
private struct PlaceRow: View {
    let name: String
    let place: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name)
                .font(Theme.mono(12, .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: place)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.text2)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.22)))
    }
}
