import SwiftUI

/// 新建文件夹、用所选项新建文件夹的对话框（v0.8 设计稿画板 525、526，`.nf8`；规格 NF-06、NF-32）：
/// 外壳是公用的 `YilanDialog`，盖住整个窗口（包括边栏）。
/// 从上到下：（用所选项新建时）叠放的缩略图和数量、标题、一行说明、受保护的一行；名字框（高 30）、红字说明、“建在…”一行、两个按钮。
/// 回车、Esc 在按键分发那一层处理（BrowserModel.handleFolderDialogKey），这里的按钮只管鼠标
struct NewFolderDialog: View {
    let dialog: FolderDialog
    @Binding var name: String
    let onCancel: () -> Void
    let onCreate: () -> Void

    /// 设计稿 .nf8 .er：#ff8a80

    var body: some View {
        YilanDialog {
            YilanDialogHead(dialog.isWithSelection ? .stack(dialog.preview, count: dialog.previewCount, tint: .primary) : .icon("folder"),
                            titleOnly: dialog.detail == nil) {
                Text(verbatim: dialog.title).yilanDialogTitle()
                if let detail = dialog.detail { Text(verbatim: detail).yilanDialogMessage() }
            }
            // 受保护的一行：前面带小锁（NF-34）
            if let note = dialog.protectedNote {
                YilanDialogBox { YilanDialogHint(symbol: "lock", text: note) }
            }
            FolderNameField(text: $name, invalid: dialog.nameInvalid,
                            focusToken: dialog.focusToken, selectAllOnFocus: true,
                            accessibilityLabel: String(localized: "名字"),
                            style: .dialog)
                .padding(.top, YilanDialogMetrics.gap)
            if let message = dialog.message {
                YilanInlineNote(message, tone: .error).padding(.top, 6)
            }
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 10.5))
                    .frame(width: 13, height: 13)
                Text(verbatim: dialog.placeLine)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: YilanMetrics.captionSize))
            .foregroundStyle(YilanColor.textTertiary)
            .padding(.top, 8)
            YilanDialogActions {
                Button(action: onCancel) { Text("取消") }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .disabled(dialog.creating)
                Button(action: onCreate) { Text(verbatim: dialog.confirmTitle) }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .disabled(!dialog.canCreate)
            }
        }
    }
}

/// 建文件夹被系统拒绝时的提示框（设计稿 525 ⑥）：黄色警告图标、标题、正文、一个“好”
struct FolderCreateFailureAlert: View {
    let failure: FolderCreateFailure
    let onDone: () -> Void

    var body: some View {
        // 回车、Esc 同对话框，在按键分发那一层处理
        YilanDialog {
            YilanDialogHead(.warning) {
                Text(verbatim: failure.title).yilanDialogTitle()
                Text(verbatim: failure.message).yilanDialogMessage()
            }
            YilanDialogActions {
                Button(action: onDone) { Text("好") }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
            }
        }
    }
}
