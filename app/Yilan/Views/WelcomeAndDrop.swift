import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 没有打开任何文件时（画板 551，UI-80 至 UI-83）：没有玻璃卡片，内容居中；底由 RootView+Cards 画（VP-36）。
/// 从上到下：一览图标 100、标题、副标题、“打开…”（唯一的主按钮）和“快捷键”、最近打开（有记录时）、“设置默认打开方式…”。
/// compact：窗口矮于 550 时（style.css `#app.short`）图标 48、标题 18、最近打开每行 26
struct WelcomeCard: View {
    let recents: [RecentFolder]
    var compact = false
    let onOpen: () -> Void
    let onOpenRecent: (RecentFolder) -> Void
    let onRemoveRecent: (RecentFolder) -> Void

    @State private var showsShortcuts = false

    /// 最近打开的列表宽 314（UI-82）
    static let recentWidth: CGFloat = 314

    var body: some View {
        VStack(spacing: compact ? 4 : 10) {
            WelcomeIcon(size: compact ? 48 : 100)
                .lookShadow([Look.welcomeIconShadow], in: Rectangle())
            Text("欢迎使用一览")
                .font(.system(size: compact ? 18 : 24, weight: .semibold))
                .tracking(0.1)
                .foregroundStyle(.white)
                .padding(.top, compact ? 4 : 7)
            Text("打开照片、视频或文件夹，开始浏览。", comment: "欢迎页副标题（UI-T16）")
                .font(.system(size: 13.5))
                .foregroundStyle(Look.welcomeSubtitle)
                .multilineTextAlignment(.center)
                .padding(.top, compact ? 0 : 3)
            HStack(spacing: 6) {
                Button(action: onOpen) {
                    Label(String(localized: "打开", comment: "欢迎页主按钮（UI-T17）。按钮上不写省略号，免得看起来像字被截断（2026-12-19 负责人）"), systemImage: "folder")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle(height: compact ? 32 : 36, minWidth: 125, horizontalPadding: 20))
                .keyboardShortcut(.defaultAction)
                Button { showsShortcuts.toggle() } label: {
                    Label("快捷键", systemImage: "keyboard")
                }
                .buttonStyle(SecondaryButtonStyle(height: compact ? 32 : 36, minor: true))
                .popover(isPresented: $showsShortcuts, arrowEdge: .bottom) { ShortcutList() }
            }
            .padding(.top, compact ? 6 : 14)
            .padding(.bottom, compact ? 6 : 10)

            if !recents.isEmpty {
                RecentList(recents: recents, compact: compact, onOpen: onOpenRecent, onRemove: onRemoveRecent)
                    .padding(.top, compact ? 0 : 8)
            }

            // 最下面一个链接：打开设置 › 文件格式（UI-83；一览不自己改默认打开方式，spec DF-10）
            DefaultViewerLink()
                .padding(.top, compact ? 2 : 15)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.vertical, 12)
    }
}

/// 最近打开（UI-82，VP-38）：上沿一条 separator，标题“最近打开”，每行 45 高：文件夹图标、名字（中等）、
/// 右边小字写上一级文件夹名、最右一个向右的箭头。不再有封面和“N 个文件”
struct RecentList: View {
    let recents: [RecentFolder]
    var compact = false
    let onOpen: (RecentFolder) -> Void
    let onRemove: (RecentFolder) -> Void
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Look.separator).frame(height: Look.hairline(displayScale))
            Text("最近打开")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Look.sectionHeader)
                .padding(EdgeInsets(top: compact ? 6 : 16, leading: 10, bottom: compact ? 2 : 8, trailing: 10))
                .accessibilityAddTraits(.isHeader)
            ForEach(recents) { folder in
                RecentRow(folder: folder, height: compact ? 26 : 45) { onOpen(folder) }
                    .contextMenu {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                        Button("从列表中移除") { onRemove(folder) }
                    }
            }
        }
        .frame(width: WelcomeCard.recentWidth)
        .multilineTextAlignment(.leading)
    }
}

/// 最近打开的一行（UI-82）：高 45，左右 10，间隔 12；图标 22、#73B9EC；名字 13.5 中等；上一级 12 号；箭头 13
struct RecentRow: View {
    let folder: RecentFolder
    var height: CGFloat = 45
    let action: () -> Void
    @State private var hovering = false

    /// 右边小字：上一级文件夹的显示名（只看路径文字，不读盘）；盘根、/Volumes 下的盘没有上一级可写
    static func parentName(of folder: RecentFolder) -> String? {
        let parent = (folder.path as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != folder.path, parent != "/Volumes" else { return nil }
        return FolderDisplayName.name(ofPath: parent)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.system(size: height < 30 ? 15 : 19))
                    .foregroundStyle(Look.recentIcon)
                    .frame(width: 22)
                Text(verbatim: folder.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Look.recentName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let parent = Self.parentName(of: folder) {
                    Text(verbatim: parent)
                        .font(.system(size: 12))
                        .foregroundStyle(Look.recentDetail)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Look.recentChevron)
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Look.recentHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(folder.displayPath)
    }
}

/// 快捷键一览（欢迎界面“快捷键”按钮）
struct ShortcutList: View {
    /// 左边按键（符号不翻译，只有“空格”要翻译），右边说明
    private let rows: [(String, LocalizedStringResource)] = [
        ("← → ↑ ↓", "上一个 / 下一个"),
        ("Home / End", "第一个 / 最后一个"),
        ("⌘1 ⌘2 ⌘3", "全部 / 只看图片 / 只看视频"),
        ("1–5 / 0", "设置星级 / 清除星级"),
        ("⌘9 / ⌘0", "适应窗口 / 实际大小"),
        ("Z", "适应窗口 ↔ 实际大小（切换）"),
        ("⌘F", "打开 / 关闭筛选面板"),
        ("⌘+ ⌘−", "放大 / 缩小"),
        ("T", "显示或隐藏缩略图栏"),
        ("I", "显示或隐藏信息面板"),
        ("F / Esc", "进入 / 退出全屏"),
        ("R / ⇧R", "向右 / 向左旋转"),
        (String(localized: "空格", comment: "快捷键列表里的空格键"), "视频：播放 / 暂停"),
        ("J / L", "视频：快退 / 快进 5 秒"),
        ("M", "视频：静音"),
        ("⌫", "移到废纸篓"),
        ("⌘Z", "撤销上一次评星 / 删除"),
        ("⌘O", "打开…"),
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
            ForEach(rows, id: \.0) { key, action in
                GridRow {
                    Text(key).font(Theme.mono(12)).foregroundStyle(.white)
                    Text(action).font(.system(size: 12.5)).foregroundStyle(Theme.text2)
                }
            }
        }
        .padding(16)
    }
}

/// 设计稿里的 App 图标（由设计稿 SVG 渲染的 PNG）
struct WelcomeIcon: View {
    let size: CGFloat

    var body: some View {
        if let image = NSImage(named: "WelcomeIcon") {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            StackedPhotosIcon()
        }
    }
}

/// 拖入窗口时的遮罩（设计稿 .drop：距窗口 10，圆角 20，2pt 白色虚线，品牌深青绿半透明模糊底）
struct DropOverlay: View {
    let summary: DropSummary

    var body: some View {
        ZStack {
            // 框外 10pt 那一圈也压暗，不露出亮的环境光（品牌深青绿，暗度同原来）
            Theme.Brand.tealNight.opacity(0.55)  // LookUsage: 允许（拖入遮罩，这一轮没改）
            VStack(spacing: 10) {
                Image(systemName: summary.acceptable ? "folder" : "nosign")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .regularGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text(summary.title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 8)
                Text(summary.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // 系统材质的模糊半径调不了：模糊 + 设计稿的品牌深青绿 62% + 一层黑，接近设计稿的暗度
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Theme.Brand.tealNight.opacity(0.62)  // LookUsage: 允许（拖入遮罩，这一轮没改）
                    Color.black.opacity(0.25)  // LookUsage: 允许（拖入遮罩，这一轮没改）
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))  // LookUsage: 允许（拖入遮罩，这一轮没改）
            }
            .padding(10)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// 拖放：进入窗口时读出拖的是什么，显示遮罩；松开后打开
struct FileDropDelegate: DropDelegate {
    @Binding var summary: DropSummary?
    let onOpen: (URL) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        // 自己拖出去的文件不算「拖入打开」（spec X8-04）。v0.8：认拖动板上的内部标记（实验 X11），gridDragging 留着做双保险
        guard BrowserModel.shared.gridDragging.isEmpty,
              NSPasteboard(name: .drag).types?.contains(.yilanInternalDrag) != true,
              // 拖的是文件夹格子（v0.8 GF-84）：不当成“拖进来一个文件夹去打开”
              NSPasteboard(name: .drag).types?.contains(.yilanFolderDrag) != true else { return false }
        return info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        withAnimation(.easeOut(duration: 0.15)) { summary = .pending }
        guard let provider = info.itemProviders(for: [.fileURL]).first else { return }
        let binding = $summary
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            let described = DropSummary.describe(url)   // 在后台线程扫描
            Task { @MainActor in
                // 已经拖出去了就不再显示
                if binding.wrappedValue != nil { binding.wrappedValue = described }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: summary?.acceptable == false ? .forbidden : .copy)
    }

    func dropExited(info: DropInfo) {
        withAnimation(.easeOut(duration: 0.15)) { summary = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let accepted = summary?.acceptable != false
        withAnimation(.easeOut(duration: 0.15)) { summary = nil }
        guard accepted, let provider = info.itemProviders(for: [.fileURL]).first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in onOpen(url) }
        }
        return true
    }
}

/// 打开设置 › 文件格式（PD-18：v0.2 的「设为默认」按钮换成这个入口；v0.8 UI-83 字改成“设置默认打开方式…”，次要的链接样子）
struct DefaultViewerLink: View {
    @State private var hovering = false

    var body: some View {
        Button { SettingsWindow.shared.show(pane: .formats) } label: {
            Text("设置默认打开方式…", comment: "欢迎页最下面的链接（UI-T20）")
                .font(.system(size: 12))
                .foregroundStyle(hovering ? Color.white : Look.cardLink)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .pointerStyle(.link)
    }
}

/// 蓝色强调按钮（设计稿 .btn.blue）
struct AccentButtonStyle: ButtonStyle {
    var height: CGFloat = 32
    var fontSize: CGFloat = 13
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(enabled ? .white : Theme.text2)
            .padding(.horizontal, height < 30 ? 12 : 16)
            .frame(height: height)
            .background(Capsule().fill(enabled ? Theme.accent : Color.white.opacity(0.1)))  // LookUsage: 允许（设置窗口、更新提示用的旧按钮，这一轮没改）
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}
