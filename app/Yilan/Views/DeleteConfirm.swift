import SwiftUI

/// 移到废纸篓前的确认框（设计稿 08 · 删除 · 确认 .alert）：
/// 外壳是公用的 `YilanDialog`。Return 确认，Esc 取消
struct DeleteConfirm: View {
    /// 要删的这一项：左边画它的缩略图（设计稿 449，C8；0.6 是应用图标）
    let item: MediaItem
    let name: String
    /// 合成的一项多出的一行（PR-127，设计稿 449）：「这一项是 RAW + JPEG，DSC_0812.ARW 会一起移走（共 2 个文件）。」
    var note: String? = nil
    @Binding var dontAsk: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        YilanDialog {
            YilanDialogHead(.item(item)) {
                Text("将“\(name)”移到废纸篓？", comment: "删除确认框标题，%@ 是文件名")
                    .truncationMode(.middle)
                    .yilanDialogTitle()
                    .help(Text(verbatim: name))
                Text(verbatim: String(localized: "可以在废纸篓里恢复，\n也可以在删除后按 ⌘Z 撤销。").yilanJoined)
                    .yilanDialogMessage()
            }
            if let note {
                ConfirmNotes(notes: [(symbol: "doc", text: note)])
            }
            YilanDialogActions {
                Toggle(isOn: $dontAsk) { Text("不再询问") }
                    .toggleStyle(YilanCheckboxStyle())
                    .fixedSize()
            } content: {
                Button(action: onCancel) { Text("取消") }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(action: onConfirm) { Text("移到废纸篓") }
                    .buttonStyle(YilanActionStyle.confirmation(.destructive))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
