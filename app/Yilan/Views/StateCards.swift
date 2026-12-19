import SwiftUI

/// “无法打开”卡片（设计稿 04 状态界面 · 无法打开）
struct ErrorCard: View {
    let name: String
    let failure: DecodeFailure
    let hasNext: Bool
    let onReveal: () -> Void
    let onNext: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.yellow.opacity(0.14))
                .frame(width: 52, height: 52)
                .overlay {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.yellow)
                }
            Text("无法打开“\(name)”")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Text("\(failure.reason)\n其他文件不受影响，可以继续浏览。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            if !failure.detail.isEmpty {
                Text(failure.detail)
                    .font(Theme.mono(11.5, .regular))
                    .foregroundStyle(Theme.text3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.25)))
                    .padding(.top, 2)
            }
            HStack(spacing: 10) {
                Button(action: onReveal) {
                    Label("在访达中显示", systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(GlassCapsuleButtonStyle())
                if hasNext {
                    Button("下一个", action: onNext)
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding(.top, 12)
        }
        .padding(EdgeInsets(top: 30, leading: 32, bottom: 26, trailing: 32))
        .frame(width: 400)
        .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// 空文件夹（设计稿 04 状态界面 · 空文件夹）
struct EmptyFolderCard: View {
    /// 边栏看得见（停靠或临时浮出）时标题写文件夹名、第二句换成“子文件夹可以在左边的边栏里打开”（v0.8 SB-90，画板 524）；
    /// 边栏收起时和 0.7 一样
    var sidebarVisible = false
    var folderName = ""
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            StackedPhotosIcon().padding(.bottom, 6)
            Text(sidebarVisible ? "“\(folderName)”里没有图片或视频" : "这个文件夹里没有图片或视频")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 6)
            Text(sidebarVisible
                 ? "一览可以打开 JPEG、PNG、HEIF、RAW、WebP、GIF、SVG、TIFF、BMP、MP4、M4V、MOV。\n里面的子文件夹可以在左边的边栏里打开。"
                 : "一览可以打开 JPEG、PNG、HEIF、RAW、WebP、GIF、SVG、TIFF、BMP、MP4、M4V、MOV。\n也可以把其他文件夹拖到这里。")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            Button(action: onOpen) {
                Label("打开其他文件夹…", systemImage: "folder")
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 12)
        }
        .padding(EdgeInsets(top: 30, leading: 32, bottom: 26, trailing: 32))
        .frame(width: 440)
        .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// 三张叠起来的照片图标（空文件夹卡片上的插图）
struct StackedPhotosIcon: View {
    var body: some View {
        ZStack {
            card(opacity: 0.05, stroke: 0.3).rotationEffect(.degrees(-10)).offset(x: -12, y: 4)
            card(opacity: 0.05, stroke: 0.3).rotationEffect(.degrees(8)).offset(x: 10, y: -2)
            card(opacity: 0.12, stroke: 0.6)
            Image(systemName: "photo")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(width: 84, height: 64)
    }

    private func card(opacity: Double, stroke: Double) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.white.opacity(opacity))
            .strokeBorder(.white.opacity(stroke), lineWidth: 1.5)
    }
}

/// 顶部提示条（设计稿 .toast），例如“只看视频 · 4 个”
struct ToastView: View {
    let toast: Toast
    var onAction: ((ToastAction) -> Void)? = nil

    var body: some View {
        if toast.action == .openPairSettings, let detail = toast.detail {
            linkWrapping(detail)
        } else if toast.wraps {
            // 最长的几条警告条（PR-145）：放得下时和 0.6 一样一行；超过「窗口宽度减 32」时折成两行
            ViewThatFits(in: .horizontal) {
                singleLine.fixedSize(horizontal: true, vertical: false)
                twoLines
            }
        } else {
            singleLine
        }
    }

    /// 折成两行的警告条（PR-145）：图标在左，正文最多两行，后面跟着补充说明（圆点和可以点的链接照一行时的写法）；
    /// 深色实底，高随文字（两行时约 50，同 PR-272 的两行提示条）
    private var twoLines: some View {
        var body = AttributedString(toast.text)
        body.font = .system(size: 12, weight: .medium)
        if let note = toast.note {
            // 「· 那里现在有 N 项」：次要文字色（v0.8 FV-100，画板 535）
            var tail = AttributedString("  " + note)
            tail.font = .system(size: 12, weight: .regular)
            tail.foregroundColor = Theme.text2
            body += tail
        }
        if let detail = toast.detail {
            if !toast.dotless, toast.action != .copyFrame, toast.action != .openSettings {
                var dot = AttributedString("  ·  ")
                dot.font = .system(size: 12, weight: .medium)
                dot.foregroundColor = Theme.text3
                body += dot
            } else {
                body += AttributedString("  ")
            }
            var link = AttributedString(detail)
            link.font = .system(size: 12, weight: toast.action == nil ? .medium : .semibold)
            link.foregroundColor = toast.action == nil ? Theme.text2 : Theme.link
            if toast.action != nil { link.link = Self.actionURL }
            body += link
        }
        return HStack(spacing: 8) {
            if !toast.symbol.isEmpty {
                Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(toast.tone == .warning ? Theme.yellow : .white)
            }
            Text(body)
                .lineLimit(2)
                .lineSpacing(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .tint(Theme.link)
                .environment(\.openURL, OpenURLAction { _ in
                    if let action = toast.action { onAction?(action) }
                    return .handled
                })
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .background {
            if toast.solid {
                Capsule().fill(Color.black.opacity(0.72))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
        .modifier(GlassIfNeeded(enabled: !toast.solid))
    }

    /// 第一次遇到合成一项的提示（v0.7 设计稿 451，PR-263 至 PR-272）：正文后面直接跟蓝色「设置…」，没有圆点；
    /// 窄窗口放不下时折成两行（高 50），「设置…」跟在第二行末尾（PR-272）
    private func linkWrapping(_ detail: String) -> some View {
        var body = AttributedString(toast.text + "\u{2003}")
        body.font = .system(size: 12, weight: .medium)
        var link = AttributedString(detail)
        link.font = .system(size: 12, weight: .semibold)
        link.foregroundColor = Theme.link
        link.link = Self.actionURL
        return HStack(spacing: 8) {
            Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
            Text(body + link)
                .lineLimit(2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .tint(Theme.link)
                .environment(\.openURL, OpenURLAction { _ in
                    if let action = toast.action { onAction?(action) }
                    return .handled
                })
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .modifier(GlassIfNeeded(enabled: true))
    }

    private static let actionURL = URL(string: "yilan-toast:action")!

    private var singleLine: some View {
        HStack(spacing: 8) {
            // symbol 为空：不画图标（「已清除筛选 · 恢复」，设计稿 420）
            if !toast.symbol.isEmpty {
                Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(toast.tone == .warning ? Theme.yellow : .white)
            }
            // 放不下时只截短这一段（尾部省略号）；后面的「·」和「⌘Z 撤销」等始终完整
            Text(verbatim: toast.text).font(.system(size: 12, weight: .medium))
                .truncationMode(.tail)
            if let note = toast.note {
                // 「· 那里现在有 N 项」：接在正文后面，次要文字色（v0.8 FV-100，画板 535）；放不下时先截短正文，这半句完整
                Text(verbatim: note).font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.text2)
                    .fixedSize()
                    .layoutPriority(1)
            }
            if let detail = toast.detail {
                // 设计稿：圆点白 44%，补充说明白 68%；可以点的是蓝色链接（#64B5FF，600 字重）
                Group {
                    // 存不了的警告条：正文后面直接跟「拷贝当前画面」，没有圆点（设计稿 436）；
                    // 常用文件夹的「打开设置」、送到常用文件夹之后的「⌘Z 撤销」也一样（v0.7 设计稿 464）
                    if toast.action != .copyFrame, toast.action != .openSettings, !toast.dotless {
                        Text(verbatim: "·").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text3)
                    }
                    detailView(detail)
                }
                .fixedSize()
                .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background {
            if toast.solid {
                Capsule().fill(Color.black.opacity(0.72))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
        .modifier(GlassIfNeeded(enabled: !toast.solid))
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        if let action = toast.action {
            Button { onAction?(action) } label: {
                Text(verbatim: detail)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.link)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        } else {
            Text(verbatim: detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
        }
    }
}

private struct GlassIfNeeded: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.regularGlass(Capsule()) } else { content }
    }
}

/// RAW 解码中提示（设计稿 .chip）。系统 API 不提供解码进度，所以只显示转圈
struct RawDecodingChip: View {
    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small).tint(.white)
            Text("RAW · 正在解码高清版本").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(height: 34)
        .regularGlass(Capsule())
    }
}

// MARK: - 筛选结果为空（v0.8 第二轮界面准备提交从 FilterViews.swift 挪过来）

/// 结果为空（设计稿“没有符合条件的文件”，spec F-05）
struct EmptyFilterResultCard: View {
    let condition: String
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            FunnelIcon(size: 26)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.1)))
                .padding(.bottom, 2)
            Text("没有符合条件的文件")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 6)
            (Text("当前筛选：\(condition)", comment: "空结果卡片；%@ 是类型和条件，例如“视频 · ≥5 星”") + Text(verbatim: "\n")
             + Text("放宽条件，或清除筛选后查看全部文件。"))
                .font(.system(size: 13))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.text2)
            Button("清除筛选", action: onClear)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 12)
        }
        .padding(EdgeInsets(top: 30, leading: 32, bottom: 26, trailing: 32))
        .frame(width: 420)
        .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
