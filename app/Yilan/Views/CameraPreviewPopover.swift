import SwiftUI

/// 信息行、信息条里黄色「相机预览图」可以点（v0.6 PV2）：模型给的开关状态、气泡内容、导出动作
struct PreviewPopoverHook {
    var isOpen: Binding<Bool>
    var content: CameraPreviewPopoverContent
    var onToggle: () -> Void
    var onExport: () -> Void
}

/// 可以点的黄色标签：平时、悬停（底 28% + 1pt 黄描边）、气泡打开（底 34%）三种样子（设计稿 341）。
/// 点了在它正上方弹出气泡；再点、点外面、按 Esc、切到别的图片都会关（spec PV2-04）
struct PreviewTagButton: View {
    let text: String
    let hook: PreviewPopoverHook
    @State private var hovering = false

    var body: some View {
        let open = hook.isOpen.wrappedValue
        Button(action: hook.onToggle) {
            PreviewTag(text: text, fill: open ? 0.34 : hovering ? 0.28 : 0.16, stroke: hovering && !open)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .popover(isPresented: hook.isOpen, arrowEdge: .top) {
            CameraPreviewPopover(content: hook.content, onExport: hook.onExport)
        }
    }
}

/// 气泡（设计稿 340、341）：黄色眼睛图标 + 标题；正文；「导出为 JPEG」按钮和灰色 ⇧⌘E。
/// 宽 320（英文 340），内边距 13 / 15 / 14
struct CameraPreviewPopover: View {
    let content: CameraPreviewPopoverContent
    let onExport: () -> Void

    private var english: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "eye").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.previewTag)
                    .frame(width: 16)
                Text("正在显示相机预览图").yilanPopoverTitle()
            }
            Text(verbatim: content.body)
                .font(.system(size: YilanMetrics.smallLabelSize))
                .lineSpacing(12 * 0.6 - 2)
                .foregroundStyle(YilanColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if content.showsExport {
                Button(action: onExport) {
                    HStack(spacing: 8) {
                        Text("导出为 JPEG")
                        Text(verbatim: "⇧⌘E").font(.system(size: 11)).foregroundStyle(YilanColor.textSecondary)
                    }
                }
                .buttonStyle(YilanActionStyle.hint(.secondary))
                .disabled(!content.canExport)
                .padding(.top, 2)
            }
        }
        .padding(EdgeInsets(top: 13, leading: 15, bottom: 14, trailing: 15))
        .frame(width: english ? 340 : 320, alignment: .leading)
        .modifier(YilanPopoverBackdrop())
    }
}
