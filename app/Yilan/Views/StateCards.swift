import SwiftUI

// v0.8 第二轮界面（UI7，规格 UI-84 至 UI-88、VP-37 至 VP-42）：状态卡片不带玻璃，只有图标、字和按钮，
// 放在照片区中间；主按钮是强调色胶囊，次按钮是白 10% 底。视觉数值都在 Look（参数表和“丙补充”）

/// “无法打开”卡片（画板 553，UI-86）：44 的警告图标、标题、原因，按钮照 0.7（“在访达中显示”“下一个”，7.15 第 7 项）
struct ErrorCard: View {
    let name: String
    let failure: DecodeFailure
    let hasNext: Bool
    let onReveal: () -> Void
    let onNext: () -> Void

    /// 说明：有具体原因写原因（需求要保留出错原因），没有时写 UI-T25
    var message: String {
        let reason = failure.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty
            ? String(localized: "文件可能已损坏或格式不受支持。", comment: "打不开的图片，没有具体原因时的说明（UI-T25）")
            : reason
    }

    var body: some View {
        StateCardStack {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(Look.cardIcon)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            StateCardTitle(text: String(localized: "无法打开这张图片", comment: "打不开的图片，卡片标题（UI-T24）"))
                .help(name)
            StateCardMessage(text: message)
        } buttons: {
            Button(String(localized: "在访达中显示"), action: onReveal)
                .buttonStyle(SecondaryButtonStyle())
            if hasNext {
                Button(String(localized: "下一个"), action: onNext)
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}

/// 空文件夹（画板 547，UI-84）：青色文件夹插画、标题（SB-T29，边栏开不开都写这一句）、说明（有子文件夹 UI-T21，没有 UI-T22）；
/// 边栏没显示、并且有子文件夹时，主按钮“显示文件夹边栏”（UI-T23），旁边是次按钮“打开其他文件夹”；其余情况只有“打开其他文件夹”
struct EmptyFolderCard: View {
    /// 边栏此刻显示着（停靠或浮出）：不出“显示文件夹边栏”
    var sidebarVisible = false
    var folderName = ""
    /// 打开时已经读到的内容里有没有子文件夹（不另外读盘，UI-84）
    var hasSubfolders = false
    var onShowSidebar: () -> Void = {}
    let onOpen: () -> Void

    var showsSidebarButton: Bool { !sidebarVisible && hasSubfolders }

    var body: some View {
        StateCardStack {
            EmptyFolderArt()
            StateCardTitle(text: String(localized: "“\(folderName)”里没有图片或视频",
                                        comment: "空文件夹卡片标题，边栏开着时（SB-T29）；%@ 是文件夹名"))
            StateCardMessage(text: hasSubfolders
                             ? String(localized: "可以在边栏里继续浏览子文件夹。", comment: "空文件夹说明，有子文件夹时（UI-T21）")
                             : String(localized: "试试打开其他文件夹。", comment: "空文件夹说明，没有子文件夹时（UI-T22）"))
        } buttons: {
            if showsSidebarButton {
                Button(action: onShowSidebar) {
                    Label(String(localized: "显示文件夹边栏", comment: "空文件夹的主按钮（UI-T23）"), systemImage: "sidebar.left")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())
            }
            Button(String(localized: "打开其他文件夹", comment: "空文件夹卡片的按钮。按钮上不写省略号（2026-12-19 负责人）"), action: onOpen)
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// 状态卡片的排法（style.css `.statecard`）：上下排，间隔 10；标题前多 4；按钮一排上下各多 10、按钮间隔 10
struct StateCardStack<Top: View, Buttons: View>: View {
    @ViewBuilder let top: () -> Top
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(spacing: 10) {
            top()
            // 上沿多 2：设计稿 .buttons{margin:10px 0}，加上浏览器里中文行高比系统排版高出的一点（对照画板 547、553 量）
            HStack(spacing: 10) { buttons() }
                .padding(.top, 12)
                .padding(.bottom, 10)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.vertical, 12)
    }
}

/// 卡片标题：20 号半粗，白（UI-84）；很长的文件夹名从中间省略
struct StateCardTitle: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            // 设计稿 h1 margin-top 4；多 2.5 补浏览器里 20 号字的行高（对照画板 547、553 量）
            .padding(.top, 6.5)
    }
}

/// 卡片说明：13 号，#C0C2C6
struct StateCardMessage: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 13))
            .foregroundStyle(Look.cardText)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            // 补浏览器里标题和说明之间多出的行高（对照画板 547、553 量）
            .padding(.top, 3)
    }
}

/// 空文件夹的青色文件夹插画（VP-39，material.css `.empty-folder`）：66 × 47，后片、纸、前片
struct EmptyFolderArt: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            // 后片和左上的签
            UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 8,
                                   style: .continuous)
                .fill(Look.EmptyFolderArt.back)
            UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 5, style: .continuous)
                .fill(Look.EmptyFolderArt.tab)
                .frame(width: 27, height: 10)
                .offset(y: -5)
            // 纸：离四边 5、5、8
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Look.EmptyFolderArt.paper)
                .padding(EdgeInsets(top: 5, leading: 5, bottom: 8, trailing: 5))
            // 前片：从 10 往下，往前微微倾斜
            UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 6,
                                   style: .continuous)
                .fill(Look.EmptyFolderArt.front)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 6,
                                                style: .continuous)
                    .strokeBorder(Look.EmptyFolderArt.frontRim, lineWidth: 1))
                .padding(EdgeInsets(top: 10, leading: -1, bottom: -1, trailing: -1))
                .rotation3DEffect(.degrees(-9), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.6)
                .lookShadow([Look.EmptyFolderArt.shadow], in: Rectangle())
        }
        .frame(width: 66, height: 47)
        .padding(.vertical, 10)
        .accessibilityHidden(true)
    }
}

/// 三张叠起来的照片图标（找不到一览图标时的替代）
struct StackedPhotosIcon: View {
    var body: some View {
        ZStack {
            card(opacity: 0.05, stroke: 0.3).rotationEffect(.degrees(-10)).offset(x: -12, y: 4)
            card(opacity: 0.05, stroke: 0.3).rotationEffect(.degrees(8)).offset(x: 10, y: -2)
            card(opacity: 0.12, stroke: 0.6)
            Image(systemName: "photo")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Look.cardText)
        }
        .frame(width: 84, height: 64)
    }

    private func card(opacity: Double, stroke: Double) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.white.opacity(opacity))  // LookUsage: 允许（找不到图标时的替代图，不在第二轮设计稿里）
            .strokeBorder(.white.opacity(stroke), lineWidth: 1.5)  // LookUsage: 允许（同上）
    }
}

// MARK: - 按钮（VP-37，参数表 primaryButton、fillButton、buttonSheen）

/// 主按钮：强调色胶囊（accentFill 上叠白 10% → 0），白字中等，上沿 0.5 点白 28%，外沿 0.5 点黑 25%，`0 1 3 黑 30%`；
/// 悬停亮 8%，按下暗 10%。欢迎页“打开…”（高 36、最小宽 125）、空文件夹“显示文件夹边栏”、筛选为空“清除筛选”
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var minWidth: CGFloat = 0
    var horizontalPadding: CGFloat = 18
    var fontSize: CGFloat = 13

    func makeBody(configuration: Configuration) -> some View {
        PrimaryCapsuleBody(configuration: configuration, height: height, minWidth: minWidth, horizontalPadding: horizontalPadding,
                           fontSize: fontSize)
    }
}

private struct PrimaryCapsuleBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let minWidth: CGFloat
    let horizontalPadding: CGFloat
    let fontSize: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let spec = Look.primaryButton
        let brightness = configuration.isPressed ? -spec.pressDarken : hovering ? spec.hoverBrighten : 0
        configuration.label
            .labelStyle(ButtonIconLabelStyle())
            .font(.system(size: fontSize, weight: spec.weight))
            .foregroundStyle(spec.text)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height, maxHeight: height)
            .background {
                ZStack {
                    Capsule().fill(spec.fill)
                    Capsule().fill(spec.gloss)
                }
                .brightness(brightness)
                .overlay(ButtonSheen(color: Look.buttonSheenPrimary))
                .lookShadow(spec.shadow, in: Capsule())
            }
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// 次按钮：白 10% 底，上沿 0.5 点白 12%，下方 `0 0.5 1.5 黑 25%`；悬停白 14%，按下白 18%（细节稿第 40 条）。
/// minor 为真：欢迎页“快捷键”那种平时没有底、悬停白 8% 的（polish.css `.welcome .buttons button.minor`）
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var minor = false
    var horizontalPadding: CGFloat = 18
    var fontSize: CGFloat = 13

    func makeBody(configuration: Configuration) -> some View {
        SecondaryBody(configuration: configuration, height: height, minor: minor, horizontalPadding: horizontalPadding,
                      fontSize: fontSize)
    }
}

private struct SecondaryBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let minor: Bool
    let horizontalPadding: CGFloat
    let fontSize: CGFloat
    @State private var hovering = false

    var body: some View {
        let fill = configuration.isPressed ? Look.secondaryPress
            : hovering ? (minor ? Look.fillHover : Look.secondaryHover)
            : (minor ? Color.clear : Look.fillButton)
        configuration.label
            .labelStyle(ButtonIconLabelStyle())
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(Look.secondaryText)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height, maxHeight: height)
            .background {
                if minor {
                    Capsule().fill(fill)
                } else {
                    Capsule().fill(fill)
                        .overlay(ButtonSheen(color: Look.buttonSheen))
                        .lookShadow([Look.buttonDrop], in: Capsule())
                }
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// 按钮里的图标：16 点，和字隔 7，图标线宽照 iconStrokeList（SF Symbols 用常规字重）
private struct ButtonIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 14, weight: .regular))
            configuration.title
        }
    }
}

/// 按钮上沿的 0.5 点高光（css `inset 0 .5px 0`）
private struct ButtonSheen: View {
    let color: Color

    var body: some View {
        Capsule()
            .strokeBorder(LinearGradient(stops: [.init(color: color, location: 0), .init(color: .clear, location: 0.08)],
                                         startPoint: .top, endPoint: .bottom),
                          lineWidth: Look.buttonSheenWidth)
            .allowsHitTesting(false)
    }
}

// MARK: - 玻璃浮层（VP-11、VP-41）

extension View {
    /// 丙包的玻璃浮层（提示条、视频控制条、倍速菜单）：底色 tint 叠在系统玻璃上，1 点 glassStroke 描边、内侧上沿 glassSheen，
    /// 阴影按参数表一层层叠。macOS 15 的系统玻璃是半透明材质（VP-43），描边和阴影照参数表
    func stateGlass<S: InsettableShape>(_ shape: S, tint: LinearGradient, shadow: [Look.Shadow]) -> some View {
        background(shape.fill(tint))
            .systemGlass(shape)
            .overlay(shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth).allowsHitTesting(false))
            .overlay(GlassTopSheen(shape: shape).allowsHitTesting(false))
            .lookShadow(shadow, in: shape)
    }
}

/// 玻璃内侧上沿 1 点的高光（css `inset 0 1px 0`）：沿着形状的上半圈描一道，往下很快淡掉
private struct GlassTopSheen<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        GeometryReader { geo in
            let fade = min(1, 3 / max(geo.size.height, 1))
            shape.inset(by: Look.glassStrokeWidth)
                .strokeBorder(LinearGradient(stops: [.init(color: Look.glassSheen, location: 0), .init(color: .clear, location: fade)],
                                             startPoint: .top, endPoint: .bottom),
                              lineWidth: Look.glassSheenWidth)
        }
    }
}

// MARK: - 欢迎页、空文件夹的底（VP-36）

/// 欢迎页的底（material.css `#app.vacant` 里有欢迎页时）：深色底上一团品牌青的光（横半径 450、竖半径 360），
/// 中心在看图区横向中间、上下 27% 处
struct WelcomeBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let glow = Look.welcomeGlowSize
            ZStack {
                Look.welcomeBase
                Rectangle()
                    .fill(EllipticalGradient(colors: [Look.welcomeGlow, Look.welcomeGlow.opacity(0)], center: .center,
                                             startRadiusFraction: 0, endRadiusFraction: 0.5))
                    .frame(width: glow.width * 2, height: glow.height * 2)
                    .position(x: geo.size.width / 2, y: geo.size.height * Look.welcomeGlowCenterY)
            }
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 空文件夹的底（material.css `#app.vacant`）：#141517 上一团很淡的灰青光，横半径 48%、竖半径 65%，中心在 50%、42%
struct VacantBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Look.vacantBase
                Rectangle()
                    .fill(EllipticalGradient(colors: [Look.vacantGlow, Look.vacantGlow.opacity(0)], center: .center,
                                             startRadiusFraction: 0, endRadiusFraction: 0.5))
                    .frame(width: geo.size.width * 0.96, height: geo.size.height * 1.3)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.42)
            }
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 顶部提示条（设计稿 .toast），例如“只看视频 · 4 个”。v0.8 第二轮（UI-88、VP-11）：圆角 20、字 12 号，
/// 玻璃同路径菜单、筛选面板（glassStroke、glassSheen、shadowMenu）；位置由 overlays 定（乙）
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
            link.foregroundColor = toast.action == nil ? Theme.text2 : Look.accentTint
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
                .tint(Look.accentTint)
                .environment(\.openURL, OpenURLAction { _ in
                    if let action = toast.action { onAction?(action) }
                    return .handled
                })
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .modifier(ToastSurface(solid: toast.solid))
    }

    /// 第一次遇到合成一项的提示（v0.7 设计稿 451，PR-263 至 PR-272）：正文后面直接跟蓝色「设置…」，没有圆点；
    /// 窄窗口放不下时折成两行（高 50），「设置…」跟在第二行末尾（PR-272）
    private func linkWrapping(_ detail: String) -> some View {
        var body = AttributedString(toast.text + "\u{2003}")
        body.font = .system(size: 12, weight: .medium)
        var link = AttributedString(detail)
        link.font = .system(size: 12, weight: .semibold)
        link.foregroundColor = Look.accentTint
        link.link = Self.actionURL
        return HStack(spacing: 8) {
            Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
            Text(body + link)
                .lineLimit(2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .tint(Look.accentTint)
                .environment(\.openURL, OpenURLAction { _ in
                    if let action = toast.action { onAction?(action) }
                    return .handled
                })
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .modifier(ToastSurface(solid: false))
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
        .modifier(ToastSurface(solid: toast.solid))
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        if let action = toast.action {
            Button { onAction?(action) } label: {
                Text(verbatim: detail)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Look.accentTint)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        } else {
            Text(verbatim: detail).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
        }
    }
}

/// 提示条的底：平时是玻璃浮层（VP-11），警告条是深色实底（0.7 PR-145 的写法，描边改成 glassStroke）
private struct ToastSurface: ViewModifier {
    let solid: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Look.toastRadius, style: .continuous)
        if solid {
            content
                .background(shape.fill(Look.toastSolid))
                .overlay(shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth))
                .lookShadow(Look.shadowMenu, in: shape)
        } else {
            content.stateGlass(shape, tint: Look.popupTint, shadow: Look.shadowMenu)
        }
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
        .stateGlass(RoundedRectangle(cornerRadius: Look.toastRadius, style: .continuous), tint: Look.popupTint, shadow: Look.shadowMenu)
    }
}

// MARK: - 筛选结果为空（v0.8 第二轮界面准备提交从 FilterViews.swift 挪过来）

/// 结果为空（设计稿“没有符合条件的文件”，spec F-05）。v0.8 第二轮（UI-87）：不带玻璃，文字的大小和层级同空文件夹卡片；
/// 文字照 0.7（写出当前的筛选条件），“清除筛选”是主按钮
struct EmptyFilterResultCard: View {
    let condition: String
    let onClear: () -> Void

    var body: some View {
        StateCardStack {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(Look.cardIcon)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            StateCardTitle(text: String(localized: "没有符合条件的文件"))
            (Text("当前筛选：\(condition)", comment: "空结果卡片；%@ 是类型和条件，例如“视频 · ≥5 星”") + Text(verbatim: "\n")
             + Text("放宽条件，或清除筛选后查看全部文件。"))
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(Look.cardText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        } buttons: {
            Button(String(localized: "清除筛选"), action: onClear)
                .buttonStyle(PrimaryCapsuleButtonStyle())
        }
    }
}
