import SwiftUI

// v0.8 第二轮界面（UI7，规格 UI-84 至 UI-88、VP-37 至 VP-42）：状态卡片不带玻璃，只有图标、字和按钮，
// 放在照片区中间；主按钮是强调色胶囊，次按钮是白 10% 底。视觉数值都在 Look（参数表和“丙补充”）

/// “无法打开”卡片（画板 553，UI-86）：44 的警告图标、标题、原因，按钮照 0.7（“在访达中显示”“下一个”，7.15 第 7 项）
struct ErrorCard: View {
    let name: String
    let failure: DecodeFailure
    /// 打不开的是视频：标题写“无法播放这个视频”（UI-T24a），不写“图片”
    var isVideo = false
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

    /// 标题：图片 UI-T24，视频 UI-T24a
    static func title(isVideo: Bool) -> String {
        isVideo
            ? String(localized: "无法播放这个视频", comment: "打不开的视频，卡片标题（UI-T24a）")
            : String(localized: "无法打开这张图片", comment: "打不开的图片，卡片标题（UI-T24）")
    }

    var body: some View {
        StateCardStack {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(Look.cardIcon)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            StateCardTitle(text: Self.title(isVideo: isVideo))
                .help(name)
            StateCardMessage(text: message)
        } buttons: {
            Button(String(localized: "在访达中显示"), action: onReveal)
                .buttonStyle(YilanActionStyle(.secondary))
            if hasNext {
                Button(String(localized: "下一个"), action: onNext)
                    .buttonStyle(YilanActionStyle(.secondary))
            }
        }
    }
}

/// 只有本层没有媒体、也没有可进入的子目录时才显示。路径按钮沿用「上一级」的导航。
struct EmptyFolderCard: View {
    let parentName: String?
    let hasOtherFiles: Bool
    let size: CGSize
    let onBack: () -> Void
    let onOpen: () -> Void

    var body: some View {
        let open = String(localized: "打开其他文件夹")
        let back = parentName.map { String(localized: "返回“\($0)”") }
        let font = NSFont.systemFont(ofSize: YilanMetrics.labelSize, weight: .medium)
        // 两侧内距各 15，系统胶囊另留一点。窄窗先省略目录名，再改上下排。
        func width(_ title: String, _ limit: CGFloat) -> CGFloat {
            min(limit, Self.buttonLimit, max(YilanMetrics.actionWidth, ceil((title as NSString).size(withAttributes: [.font: font]).width) + 34))
        }
        let available = max(0, size.width - 32)
        let openWidth = width(open, available)
        let horizontal = back == nil || available >= 2 * openWidth + 10
        let limit = horizontal ? available - openWidth - 10 : available
        return StateCardStack(margin: 16, vertical: !horizontal) {
            Image("VacantFolder")
                .resizable().scaledToFit()
                .frame(width: min(158, max(110, size.height * 0.16)))
                .shadow(color: Look.EmptyFolderArt.illustrationShadow, radius: 9, y: 5)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            StateCardTitle(text: hasOtherFiles ? String(localized: "没有可显示的照片或视频") : String(localized: "此文件夹为空"))
            if hasOtherFiles { StateCardMessage(text: String(localized: "这里的文件暂不支持预览。")) }
        } buttons: {
            if let back { button(back, width: width(back, limit), action: onBack) }
            button(open, width: openWidth, action: onOpen)
        }
    }

    /// 按钮最宽，再长就省略名字中间
    static let buttonLimit: CGFloat = 250

    private func button(_ title: String, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: title).truncationMode(.middle).minimumScaleFactor(1) }
            .buttonStyle(YilanActionStyle(.secondary, expand: true))
            .frame(width: width)
            .help(Text(verbatim: title))
    }
}

/// 状态卡片的排法（style.css `.statecard`）：上下排，间隔 10；标题前多 4；按钮一排上下各多 10、按钮间隔 10
struct StateCardStack<Top: View, Buttons: View>: View {
    var margin: CGFloat = 32
    /// 窗口很窄时按钮上下排
    var vertical = false
    @ViewBuilder let top: () -> Top
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(spacing: 10) {
            top()
            // 上沿多 2：设计稿 .buttons{margin:10px 0}，加上浏览器里中文行高比系统排版高出的一点（对照画板 547、553 量）
            (vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) { buttons() }
                .padding(.top, 12)
                .padding(.bottom, 10)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, margin)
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
            .font(.system(size: YilanMetrics.labelSize))
            .foregroundStyle(Look.cardText)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            // 补浏览器里标题和说明之间多出的行高（对照画板 547、553 量）
            .padding(.top, 3)
    }
}

/// 空状态的一行：图标视图里只剩文件夹时放在格子下面，字 13，按钮高 28，间距 14
struct StateCardLine: View {
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: text).font(.system(size: YilanMetrics.labelSize)).foregroundStyle(YilanColor.textSecondary)
            Button(button, action: action).buttonStyle(YilanActionStyle(.secondary, height: 28))
        }
    }
}

/// 空状态只有字：侧栏列表
struct StateCardText: View {
    let text: String

    var body: some View {
        Text(verbatim: text).font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary)
            .multilineTextAlignment(.center).padding(.vertical, 8)
    }
}

/// 空文件夹的青色文件夹插画（VP-39，material.css `.empty-folder`）：66 × 47，后片、纸、前片
struct EmptyFolderArt: View {
    /// 上下各留 10（卡片里用）；图标视图的文件夹格子不要留白（v0.8 GF-10，FolderTileArt）
    var padded = true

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
        .padding(.vertical, padded ? 10 : 0)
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

struct WelcomeBackdrop: View {
    var body: some View {
        Rectangle()
            .fill(EllipticalGradient(colors: Look.welcomeLight, center: UnitPoint(x: 0.5, y: 0.35),
                                     startRadiusFraction: 0, endRadiusFraction: 0.62))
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
    var onFocus: (Bool) -> Void = { _ in }

    var body: some View {
        if toast.wraps || toast.action == .openPairSettings {
            // 出问题的长句（PR-145）、第一次遇到同名文件的提示（PR-272）：放得下时一行，放不下时折成两行
            ViewThatFits(in: .horizontal) {
                singleLine.fixedSize(horizontal: true, vertical: false)
                twoLines
            }
        } else {
            singleLine
        }
    }

    /// 折成两行：图标在左，正文最多两行、行高 17，按钮在右边上下居中（VA5-82）。两行时高 50
    private var twoLines: some View {
        HStack(spacing: 8) {
            icon
            Text(sentence)
                .lineLimit(2)
                .lineSpacing(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            action.padding(.leading, 4)
        }
        .foregroundStyle(YilanColor.textPrimary)
        .padding(.leading, YilanToast.inset)
        .padding(.trailing, toast.action == nil ? YilanToast.inset : YilanToast.wrappedTrailing)
        .padding(.vertical, 8)
        .frame(minHeight: YilanToast.height)
        .modifier(YilanToastSurface(solid: toast.solid))
    }

    private var singleLine: some View {
        YilanToastBar(trailing: toast.action == nil ? YilanToast.inset : 4, solid: toast.solid) {
            icon
            // 放不下时只截短这一段（尾部省略号），后面的补充说明和按钮始终完整
            Text(verbatim: toast.text).truncationMode(.tail)
            if let note = toast.note {
                // “· 那里现在有 N 项”：接在正文后面，次要文字色（v0.8 FV-100，画板 535）
                Text(verbatim: note).font(.system(size: YilanToast.fontSize)).foregroundStyle(YilanColor.textSecondary)
                    .fixedSize()
                    .layoutPriority(1)
            }
            if let detail = plainDetail {
                Text(detail).fixedSize().layoutPriority(1)
            }
            action
        }
    }

    /// symbol 为空时不画图标（“已清除筛选”，设计稿 420）
    @ViewBuilder private var icon: some View {
        if !toast.symbol.isEmpty {
            Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(toast.tone == .warning ? Theme.yellow : YilanColor.textPrimary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var action: some View {
        if let action = toast.action {
            YilanToastAction(title: toast.detail ?? String(localized: "撤销"), shortcut: action.shortcut, onFocus: onFocus) { onAction?(action) }
        }
    }

    /// 不能点的补充说明：“· 已显示下一个”。圆点第三级文字色，说明次要文字色
    private var plainDetail: AttributedString? {
        guard toast.action == nil, let detail = toast.detail else { return nil }
        var text = AttributedString(detail)
        text.foregroundColor = YilanColor.textSecondary
        guard !toast.dotless else { return text }
        var dot = AttributedString("·  ")
        dot.foregroundColor = YilanColor.textTertiary
        return dot + text
    }

    /// 折行时正文、“那里现在有 N 项”和补充说明接成一段
    private var sentence: AttributedString {
        var body = AttributedString(toast.text)
        body.font = .system(size: YilanToast.fontSize, weight: .medium)
        if let note = toast.note {
            var tail = AttributedString("  " + note)
            tail.font = .system(size: YilanToast.fontSize)
            tail.foregroundColor = YilanColor.textSecondary
            body += tail
        }
        if var detail = plainDetail {
            detail.font = .system(size: YilanToast.fontSize, weight: .medium)
            body += AttributedString("  ") + detail
        }
        return body
    }
}

/// RAW 解码中提示（设计稿 .chip）。系统 API 不提供解码进度，所以只显示转圈
struct RawDecodingChip: View {
    var body: some View {
        YilanToastBar {
            YilanToastSpinner()
            Text("RAW · 正在解码高清版本")
        }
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
            StateCardMessage(text: String(localized: "当前筛选：\(condition)", comment: "空结果卡片；%@ 是类型和条件，例如“视频 · ≥5 星”")
                             + "\n" + String(localized: "放宽条件，或清除筛选后查看全部文件。"))
        } buttons: {
            Button(String(localized: "清除筛选"), action: onClear)
                .buttonStyle(YilanActionStyle(.primary))
        }
    }
}
