import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 1064–1067。只有装饰随时间变化。打开、回车、拖放和最近目录从首帧即可使用。
struct WelcomeCard: View {
    let recents: [RecentFolder]
    var compact = false
    var dropping = false
    let onOpen: () -> Void
    let onOpenRecent: (RecentFolder) -> Void
    let onRemoveRecent: (RecentFolder) -> Void

    @State private var start = ContinuousClock.now
    @State private var finished = false
    @ViewerReduceMotion private var reduced
    static let duration = 1.25

    var body: some View {
        let still = finished || dropping || reduced
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { _ in
            let elapsed = start.duration(to: .now).components
            let time = Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
            scene(time: still ? Self.duration : min(time, Self.duration))
        }
        .task(id: dropping || reduced) {
            if !dropping && !reduced && !finished {
                do { try await Task.sleep(until: start.advanced(by: .seconds(Self.duration)), clock: .continuous) }
                catch { return }
            }
            finished = true
        }
    }

    func scene(time: Double) -> some View {
        GeometryReader { geo in
            ZStack {
                WelcomeBackdrop()
                WelcomeSheets(time: time, recents: !recents.isEmpty)
                    .allowsHitTesting(false).accessibilityHidden(true)
                VStack(spacing: 0) {
                    WelcomeMark(time: time, size: compact ? 72 : 102)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    YilanWordmark(size: compact ? 22 : 28)
                        .frame(height: compact ? 28 : 35)
                        .accessibilityAddTraits(.isHeader)
                        .foregroundStyle(Look.paper)
                        .padding(.top, compact ? 9 : 13)
                    Text("将照片、视频或文件夹拖到这里")
                        .font(.system(size: compact ? 13 : 14))
                        .foregroundStyle(Look.welcomeSubtitle)
                        .padding(.top, compact ? 10 : 12)
                    Button(action: onOpen) {
                        HStack(spacing: 8) {
                            Image(systemName: "folder").font(.system(size: 16))
                            Text("打开").fixedSize()
                            Text(verbatim: "⌘O").font(.system(size: 11)).opacity(YilanColor.hintOpacity)
                                .padding(.leading, 9).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(YilanActionStyle(.primary, height: compact ? 35 : 38, minWidth: 146))
                    .accessibilityLabel(Text("打开"))
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, compact ? 20 : 26)
                    if !recents.isEmpty {
                        VStack(spacing: 0) {
                            YilanDivider().padding(.bottom, compact ? 4 : 10)
                            ForEach(recents) { folder in
                                SidebarRecentRow(folder: folder, height: compact ? 28 : 35,
                                                 onOpen: { onOpenRecent(folder) },
                                                 onRemove: { onRemoveRecent(folder) })
                            }
                        }
                        .frame(width: 300)
                        .padding(.top, compact ? 16 : 26)
                    }
                }
                .position(x: geo.size.width / 2, y: geo.size.height * (compact ? 0.48 : 0.455))
            }
        }
        .clipped()
    }
}

/// 与系统及快捷键窗口共用应用图标，保留系统留白。
struct WelcomeIcon: View {
    let size: CGFloat

    var body: some View {
        if let image = NSApp.applicationIconImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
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
                    .font(.system(size: YilanMetrics.labelSize))
                    .foregroundStyle(YilanColor.textSecondary)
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
        guard BrowserModel.shared.frameRequest == nil, BrowserModel.shared.gridDragging.isEmpty,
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
