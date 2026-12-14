import SwiftUI

/// 新建文件夹、用所选项新建文件夹的对话框（v0.8 设计稿画板 525、526，`.nf8`；规格 NF-06、NF-32）：
/// 宽 320、圆角 22、厚玻璃，盖住整个窗口（包括边栏）的暗层上居中。
/// 从上到下：（用所选项新建时）叠放的缩略图和数量、标题、一行说明、受保护的一行；名字框（高 30）、红字说明、“建在…”一行、两个按钮。
/// 回车、Esc 在按键分发那一层处理（BrowserModel.handleFolderDialogKey），这里的按钮只管鼠标
struct NewFolderDialog: View {
    let dialog: FolderDialog
    @Binding var name: String
    let onCancel: () -> Void
    let onCreate: () -> Void

    /// 设计稿 .nf8 .er：#ff8a80
    static let errorColor = Color(red: 1, green: 138 / 255, blue: 128 / 255)

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture {}
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            if dialog.isWithSelection {
                ConfirmStack(preview: dialog.preview, count: dialog.previewCount, tint: .blue)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity)
            }
            Text(verbatim: dialog.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            if let detail = dialog.detail {
                Text(verbatim: detail)
                    .font(.system(size: 12))
                    .lineSpacing(12 * 0.5)
                    .foregroundStyle(Theme.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            if let note = dialog.protectedNote {
                // 受保护的一行：前面带小锁（NF-34）
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "lock.fill").font(.system(size: 10, weight: .medium))
                    Text(verbatim: note).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
            FolderNameField(text: $name, invalid: dialog.nameInvalid,
                            focusToken: dialog.focusToken, selectAllOnFocus: true,
                            accessibilityLabel: String(localized: "名字"),
                            style: .dialog)
            if let message = dialog.message {
                Text(verbatim: message)
                    .font(.system(size: 11.5))
                    .lineSpacing(11.5 * 0.45)
                    .foregroundStyle(Self.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -2)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 10.5))
                    .frame(width: 13, height: 13)
                Text(verbatim: dialog.placeLine)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.text3)
            .padding(.top, -2)
            HStack(spacing: 8) {
                Button(action: onCancel) { Text("取消") }
                    .buttonStyle(AlertButtonStyle(destructive: false))
                    .disabled(dialog.creating)
                // 不能点时是灰玻璃按钮、40% 不透明（设计稿 .btn.g.off8）
                Button(action: onCreate) { Text(verbatim: dialog.confirmTitle) }
                    .buttonStyle(AlertButtonStyle(destructive: false, accent: dialog.canCreate))
                    .opacity(dialog.canCreate ? 1 : 0.4)
                    .disabled(!dialog.canCreate)
            }
            .padding(.top, 6)
        }
        .padding(EdgeInsets(top: 20, leading: 20, bottom: 16, trailing: 20))
        .frame(width: 320)
        .thickGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// 建文件夹被系统拒绝时的提示框（设计稿 525 ⑥，`.alert.k8a`：宽 340、程序图标、标题、正文、一个蓝色的“好”）
struct FolderCreateFailureAlert: View {
    let failure: FolderCreateFailure
    let onDone: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .frame(width: 56, height: 56)
                Text(verbatim: failure.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineSpacing(13.5 * 0.4)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                Text(verbatim: failure.message)
                    .font(.system(size: 12))
                    .lineSpacing(12 * 0.55)
                    .foregroundStyle(Theme.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onDone) { Text("好") }
                    .buttonStyle(AlertButtonStyle(destructive: false, accent: true))
                    .padding(.top, 12)
            }
            .padding(EdgeInsets(top: 22, leading: 20, bottom: 18, trailing: 20))
            .frame(width: 340)
            .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}
