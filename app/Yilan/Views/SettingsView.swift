import AppKit
import SwiftUI

/// 设置窗口（设计稿 05 · 设置 · 浏览，820 宽；v0.8 画板 502、533 起高 760）：左边悬浮侧边栏，右边分组列表。
/// 只放真正起作用的选项；还没做的页面显示一句说明。
/// 英文比中文长：控件不改尺寸，放不下时用更短的英文说法
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general, browsing, video, formats, cache, shortcuts
        var id: String { rawValue }
        var title: LocalizedStringResource {
            switch self {
            case .general: "通用"
            case .browsing: "浏览"
            case .video: "视频"
            case .formats: "文件格式"
            case .cache: "缓存与性能"
            case .shortcuts: "快捷键"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .browsing: "photo"
            case .video: "video.fill"
            case .formats: "doc.fill"
            case .cache: "clock.fill"
            case .shortcuts: "keyboard.fill"
            }
        }
        /// 设计稿里图标底色
        var color: Color {
            switch self {
            case .general: Color(hex: 0x8E8E93)
            case .browsing: Color(hex: 0x0A84FF)
            case .video: Color(hex: 0xFF9F0A)
            case .formats: Color(hex: 0x30D158)
            case .cache: Color(hex: 0xBF5AF2)
            case .shortcuts: Color(hex: 0x636366)
            }
        }
    }

    /// 侧边栏和搜索里出现的页。「缓存与性能」还没有选项，先不显示（v0.3.1 F1-05，代码保留，有内容后加回来）
    static let shownPanes: [Pane] = Pane.allCases.filter { $0 != .cache }

    static let size = CGSize(width: 820, height: 760)
    /// 文件格式页 20 个格式要一屏放下，窗口加高（屏幕不够高时内容区滚动）
    static func size(for pane: Pane) -> CGSize {
        pane == .formats ? CGSize(width: 820, height: max(size.height, formatsHeight)) : size
    }
    /// 文件格式页内容的实际高度（含上下内边距），量出来之前按 860
    @MainActor static var formatsHeight: CGFloat = 860

    @Bindable var settings: AppSettings
    @Bindable var language: LanguageSettings
    // 截图时可以用 `--shot-settings=general` 直接打开某一页
    @State private var nav = SettingsNavigation.shared
    private var pane: Pane {
        get { nav.pane }
        nonmutating set { nav.pane = newValue }
    }
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    /// 文件格式页的状态；只在设置窗口里创建，创建时只读系统、不改任何东西（DF-10）
    @State private var handlers = ShotHooks.formatsModel() ?? DefaultHandlers.live()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                // 快捷键页的标题、小字和底部一行不跟着表滚（画板 502），自己排
                if pane == .shortcuts { ShortcutsPane() } else { content }
            }
            .padding(.leading, 236)
            sidebar
            if let plan = handlers.pendingPlan {
                Color.black.opacity(0.38).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                FormatsPlanSheet(plan: plan, model: handlers)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, 236)
            }
            // 快捷键的冲突、恢复默认确认框（KC-58）
            ShortcutDialogLayer()
        }
        .frame(width: Self.size.width)
        .frame(maxHeight: .infinity)
        .onChange(of: nav.pane) { _, value in
            // 换到别的页取消录键（KC-30）
            ShortcutRecorder.shared.cancel()
            SettingsWindow.shared.fit(to: value)
        }
        // 点进搜索框取消录键；开始录键时搜索框让出焦点（v0.8.1 BF5）
        .onChange(of: searchFocused) { _, on in if on { ShortcutRecorder.shared.cancel() } }
        .onChange(of: ShortcutRecorder.shared.phase) { _, phase in if case .recording = phase { searchFocused = false } }
        .background(Color(hex: 0x1E1E21))
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    // MARK: - 侧边栏（距窗口 8，宽 212，圆角 14）

    private var visiblePanes: [Pane] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? Self.shownPanes : Self.shownPanes.filter { String(localized: $0.title).localizedCaseInsensitiveContains(q) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 12).padding(.bottom, 18)   // 红绿灯（由窗口摆放到这里）
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12))
                TextField("搜索", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
            }
            .foregroundStyle(Theme.text3)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
            .padding(.bottom, 10)
            ForEach(visiblePanes) { item in
                Button {
                    // 点的就是现在这一页时 pane 不变，也要取消录键（v0.8.1 BF5）
                    ShortcutRecorder.shared.cancel()
                    pane = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item.color))
                        Text(item.title).font(.system(size: 13)).foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(pane == item ? 0.12 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(width: 212)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.045)], startPoint: .top, endPoint: .bottom))
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
        .padding(8)
    }

    // MARK: - 右侧（距左 236，内边距 22 / 28，分组间距 16）

    private var content: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(pane.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.bottom, 2)
                switch pane {
                case .general: generalPane
                case .browsing: browsingPane
                case .video: videoPane
                case .formats: formatsPane
                case .shortcuts: ShortcutsPane()
                case .cache: placeholder
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            // 文件格式页：窗口高度跟着内容走（不留空白），超过屏幕时列表滚动
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard pane == .formats else { return }
                SettingsView.formatsHeight = height
                SettingsWindow.shared.fit(to: .formats)
            }
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 「设置…」从提示条打开时滚到「同名文件」一组（PR-268）；滚完清掉
        .onAppear {
            // 截图用：`--shot-keys-scroll=pairs` 浏览页滚到“同名文件”一组，下面就是评星的两行（画板 511）
            if ShotHooks.keysScroll == "pairs", pane == .browsing { nav.scrollTarget = SettingsNavigation.pairSection }
            scrollToTarget(proxy)
        }
        .onChange(of: nav.scrollTarget) { scrollToTarget(proxy) }
        .onChange(of: pane) { scrollToTarget(proxy) }
        }
    }

    private func scrollToTarget(_ proxy: ScrollViewProxy) {
        guard let target = nav.scrollTarget, pane == .browsing else { return }
        // 等这一页排好再滚
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .top) }
            nav.scrollTarget = nil
        }
    }

    @State private var updater = UpdateChecker.shared

    /// 通用（设计稿 05 · 设置 · 通用；v0.7 设计稿 461）：界面语言、常用文件夹（TF-01、SM-03）、更新检查（spec U7）
    @ViewBuilder
    private var generalPane: some View {
        languageGroup
        FavoriteFoldersSettings(settings: settings, browser: BrowserModel.shared)
        if UpdateChecker.isAvailable {
            SettingsGroup {
                SettingsRow("自动检查更新", note: "一览只在检查更新时联网，不会上传任何信息。") {
                    SettingsSwitch(isOn: Binding(get: { settings.autoCheckUpdates }, set: {
                        settings.autoCheckUpdates = $0
                        updater.autoCheckChanged()
                    }))
                }
                HStack(spacing: 12) {
                    Text("上次检查：\(UpdateDateText.lastChecked(updater.lastCheck))", comment: "设置：上次检查更新的时间")
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // 设计稿 .btn.g：高 26，字 12 的玻璃小按钮
                    Button { Task { await updater.checkNow() } } label: {
                        Text("立即检查").font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(updater.checking)
                    .opacity(updater.checking ? 0.5 : 1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 40)
            }
        }
    }

    private var languageGroup: some View {
        SettingsGroup {
            SettingsRow("语言", note: "跟随系统时：系统语言是中文或英文就用它，否则用英文。") {
                SettingsMenu(selection: $language.choice,
                             options: AppLanguage.allCases.map { ($0, $0.title) })
            }
            if language.needsRelaunch {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.accent)
                    Text("重新打开一览后生效")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("立即重新打开") { LanguageSettings.relaunch() }
                        .buttonStyle(AccentButtonStyle(height: 26, fontSize: 12))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 40)
            }
        }
    }

    @ViewBuilder
    private var browsingPane: some View {
        SettingsGroup {
            SettingsRow("启动时") {
                SettingsMenu(selection: $settings.reopenLastFolder,
                             options: [(true, "打开上次的文件夹"), (false, "显示欢迎界面")])
            }
            // 打开文件夹时用哪种视图（spec V6-02）
            SettingsRow("打开文件夹时用", note: "从访达双击一张图片打开时，始终先显示这张大图。") {
                SettingsMenu(selection: $settings.openFolderView,
                             options: [(.last, "上次的视图"), (.gallery, "画廊视图"), (.grid, "图标视图")])
            }
            SettingsRow("默认显示") {
                SettingsMenu(selection: $settings.startFilter,
                             options: AppSettings.StartFilter.allCases.map { ($0, $0.title) })
            }
            // 默认排序方式（v0.7 ST-29、ST-30）：方式和方向两个弹出菜单，换方式时方向回到起始方向
            SettingsRow("默认排序方式", isNew: true, note: "没有单独改过排序的文件夹用它；在某个文件夹里改了排序，只有那个文件夹记住。按名称排时数字按大小排：img2 在 img10 前面。") {
                HStack(spacing: 8) {
                    SettingsMenu(selection: defaultSortBinding(\.key), options: SortKey.allCases.map { ($0, $0.resource) })
                    SettingsMenu(selection: defaultSortBinding(\.ascending),
                                 options: [true, false].map { ($0, Self.directionResource(key: settings.defaultSort.key, ascending: $0)) })
                }
            }
            SettingsRow("到达最后一个时") {
                SettingsSegmented(selection: $settings.wrapAround, options: [(false, "停止"), (true, "循环到第一个")])
            }
        }
        SettingsGroup {
            SettingsRow("鼠标滚轮", note: "按住 ⌃ 时执行另一种操作。") {
                SettingsSegmented(selection: $settings.scrollZooms, options: [(false, "切换图片"), (true, "缩放")])
            }
            SettingsRow("双击图片") {
                SettingsMenu(selection: .constant(0), options: [(0, "在适应窗口和 100% 之间切换")])
            }
            // 切换图片时保持放大（v0.7 ZM-21；v0.8 去掉过，v0.8.2 按用户反馈恢复）
            SettingsRow("切换图片时保持放大", note: "放大着切到另一张时，沿用同样的比例和位置，方便比较连拍的几张。双击图片回到适应窗口。") {
                SettingsSwitch(isOn: $settings.keepZoom)
            }
        }
        pairGroup
        SettingsGroup {
            SettingsRow("评星时在画面上闪现星级", note: "按 0–5 评星后，画面上闪现约 1 秒星级。关掉后只在缩略图角上的星级小标里显示；铺满窗口时照样闪现。") {
                SettingsSwitch(isOn: $settings.flashRatingOnStage)
            }
            // 做了 KC10 时说明加上 ⇧ 的用法（KC-185）
            SettingsRow("评星后自动跳到下一张", note: BuildFeature.shiftRateAdvance.isBuilt
                        ? "按 0–5 评星后自动换到下一张。按住 ⇧ 再按评星键，只这一次反过来。" : "打开后，按 0–5 评星会立刻显示下一张。") {
                SettingsSwitch(isOn: $settings.autoAdvanceAfterRating)
            }
        }
        ratingStorageGroup
        SettingsGroup {
            SettingsRow("自动隐藏控件", note: "鼠标静止一段时间后，只显示图片。") {
                SettingsSwitch(isOn: $settings.autoHideControls)
            }
            SettingsRow("隐藏延迟") {
                HStack(spacing: 10) {
                    // 不用 step（会画刻度），在这里取整到整秒
                    Slider(value: Binding(get: { settings.hideDelay },
                                          set: { settings.hideDelay = $0.rounded() }),
                           in: AppSettings.hideDelayRange)
                        .controlSize(.small)
                        .frame(width: 150)
                    Text("\(Int(settings.hideDelay)) 秒", comment: "隐藏延迟的秒数")
                        .font(Theme.mono(12))
                        .foregroundStyle(Theme.text2)
                        .frame(width: 32, alignment: .trailing)
                }
                .disabled(!settings.autoHideControls)
                .opacity(settings.autoHideControls ? 1 : 0.45)
            }
            SettingsRow("环境光背景", note: "用当前图片的颜色铺满窗口背景。") {
                SettingsSwitch(isOn: $settings.ambientBackground)
            }
        }
        SettingsGroup {
            SettingsRow("删除前确认", note: "关闭后按 ⌫ 直接移到废纸篓，可以按 ⌘Z 撤销。一次删除多张时始终会确认。") {
                SettingsSwitch(isOn: $settings.confirmBeforeDelete)
            }
        }
        defaultViewerGroup
    }

    /// 「同名文件」一组三个开关（v0.7 设计稿 460，PR-35 至 PR-38）：改了立即生效
    private var pairGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("同名文件")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text3)
                SettingsNewTag()
            }
            .padding(.horizontal, 4)
            SettingsGroup {
                SettingsRow("同名的 RAW 和 JPEG 合成一项",
                            note: "同一个文件夹里文件名、拍摄时间、相机都相同的一个 RAW 和一个 JPEG（或 HEIF）显示成一项，删除、移动时两个文件一起走。") {
                    SettingsSwitch(isOn: pairBinding(\.pairRawJPEG))
                }
                SettingsRow("实况照片合成一项", note: "照片和它的那段小视频显示成一张照片，角上有“实况”标记，点一下可以播放。") {
                    SettingsSwitch(isOn: pairBinding(\.pairLivePhoto))
                }
                SettingsRow("相机的附带文件跟着视频走",
                            note: "删除、移动视频时，带上相机放在旁边的同名小文件（大疆的 .LRF，GoPro 的 .LRV 和 .THM）。复制时不带。") {
                    SettingsSwitch(isOn: pairBinding(\.moveCompanions))
                }
            }
        }
        .id(SettingsNavigation.pairSection)
    }

    /// 默认排序方式改了：换方式时方向回到起始方向（ST-30），通知正开着的文件夹（ST-31）
    private func defaultSortBinding<V: Hashable>(_ key: WritableKeyPath<ItemSortOrder, V>) -> Binding<V> {
        Binding(get: { settings.defaultSort[keyPath: key] }, set: { value in
            var next = settings.defaultSort
            next[keyPath: key] = value
            if next.key != settings.defaultSort.key { next = settings.defaultSort.switching(to: next.key) }
            guard next != settings.defaultSort else { return }
            settings.defaultSort = next
            BrowserModel.shared.defaultSortChanged()
        })
    }

    /// 方向的名字：按名称时升序 / 降序，按时间时最早的在前 / 最新的在前（和排序菜单是同一组词）
    private static func directionResource(key: SortKey, ascending: Bool) -> LocalizedStringResource {
        switch (key, ascending) {
        case (.name, true): LocalizedStringResource("sort.dir.ascending", defaultValue: "升序", comment: "排序方向（按名称）")
        case (.name, false): LocalizedStringResource("sort.dir.descending", defaultValue: "降序", comment: "排序方向（按名称）")
        case (_, true): LocalizedStringResource("sort.dir.oldest", defaultValue: "最早的在前", comment: "排序方向（按时间）")
        case (_, false): LocalizedStringResource("sort.dir.newest", defaultValue: "最新的在前", comment: "排序方向（按时间）")
        }
    }

    /// 开关改了：通知列表重新分组（PR-38）
    private func pairBinding(_ key: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: key] }, set: {
            settings[keyPath: key] = $0
            BrowserModel.shared.pairingSettingsChanged()
        })
    }

    /// 星级保存到哪里（spec SE-01、S-02）：两个单选 + 一行说明
    private var ratingStorageGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("星级保存到哪里")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 4)
            SettingsGroup {
                SettingsRadioRow(title: "旁边的 .xmp 小文件（不修改原图）",
                                 note: "原图一个字节都不动；换到别的软件时要连同 .xmp 一起带走。用小文件时，Lightroom、Bridge 和 Windows 不会显示 JPEG 这类图片的星级。",
                                 selected: settings.ratingStorage == .sidecar) { settings.ratingStorage = .sidecar }
                SettingsRadioRow(title: "写入图片文件内部",
                                 note: "想在 Lightroom、Bridge、Windows 里看到 JPEG、HEIF、TIFF、PNG 的星级时选这项；只对这四种格式生效，只写附加信息，不重新压缩画面。",
                                 selected: settings.ratingStorage == .embedded) { settings.ratingStorage = .embedded }
            }
            Text("RAW（ARW、CR3、NEF 等）不能写入文件内部，始终使用旁边的 .xmp。")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 4)
        }
    }

    private var defaultViewerGroup: some View {
        SettingsGroup {
            SettingsRow("默认打开方式", note: "按格式选择哪些文件双击后用一览打开。") {
                Button("在“文件格式”里设置") { pane = .formats }
                    .buttonStyle(GrayButtonStyle())
            }
        }
    }

    /// 播放的键跟着“设置 › 快捷键”变；没有键时不写（v0.8.1 BF10）
    private static var autoplayNote: LocalizedStringKey {
        let store = KeymapStore.shared
        guard let key = store.keymap.primaryKey(for: .videoPlayPause) else { return "切到视频时直接开始播放；关闭时停在第一帧。" }
        return "切到视频时直接开始播放；关闭时停在第一帧，按 \(key.label(in: store.layout)) 播放。"
    }

    private var videoPane: some View {
        SettingsGroup {
            SettingsRow("自动播放", note: Self.autoplayNote) {
                SettingsSwitch(isOn: $settings.autoplayVideo)
            }
            SettingsRow("播完后循环", note: "播到结尾后从头再播；也可以点控制条上的循环按钮。") {
                SettingsSwitch(isOn: $settings.loopVideo)
            }
        }
    }

    private var formatsPane: some View {
        FormatsPane(model: handlers)
    }

    private var placeholder: some View {
        Text("这一页的选项会在后续版本加入。")
            .font(.system(size: 13))
            .foregroundStyle(Theme.text3)
    }
}

/// 自动换行的横排
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (width: CGFloat, height: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (maxX, y + rowHeight)
    }
}

/// 设计稿 .pop：高 24 的弹出菜单（圆角 7，白 10% 底，上下箭头）
struct SettingsMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, LocalizedStringResource)]

    var body: some View {
        Menu {
            // 用内嵌的 Picker 画选项：系统菜单自己在选中的那一项前面打勾、留出勾的一栏（设计稿 533 点开位置的种类）。
            // 原来的 Label + checkmark 图标在 macOS 26 的菜单里不显示，选中的那一项看不出来
            Picker(selection: $selection) {
                ForEach(options, id: \.0) { value, title in
                    Text(title).tag(value)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                selectedTitle
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.text2)
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(options.count < 2)
    }

    private var selectedTitle: Text {
        options.first { $0.0 == selection }.map { Text($0.1) } ?? Text(verbatim: "")
    }
}

/// 设计稿 .sseg：小分段（圆角 7，白 8% 底，选中白 22%）
struct SettingsSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, LocalizedStringResource)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background {
                            if value == selection {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.white.opacity(0.22))
                                    .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}

/// 单选的一行（设计稿 .rd：16 的圆圈，选中时强调色实心 + 白点）
struct SettingsRadioRow: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(selected ? Theme.accent : Color.white.opacity(0.08))
                    .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0 : 0.25), lineWidth: 1))
                    .overlay(Circle().fill(.white).frame(width: 6, height: 6).opacity(selected ? 1 : 0))
                    .frame(width: 16, height: 16)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).foregroundStyle(.white)
                    Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 设置窗口当前显示哪一页（“查看快捷键”等地方可以直接跳到某一页）
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    var pane: SettingsView.Pane = ShotHooks.settingsPane.flatMap(SettingsView.Pane.init(rawValue:))
        .flatMap { SettingsView.shownPanes.contains($0) ? $0 : nil } ?? .browsing
    /// 打开后要滚到的那一组（用完由设置页清掉）；目前只有「同名文件」（PR-268）
    var scrollTarget: String?
    static let pairSection = "pairs"
}

/// 这一版新增的设置项后面的「新」（设计稿 .newdot：9.5 粗体，圆角 4，左右 5，粉字粉底）
struct SettingsNewTag: View {
    var body: some View {
        Text("新", comment: "设置里这一版新增的项后面的小标记（英文 New）")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Color(hex: 0xFF8AD0))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(red: 1, green: 45 / 255, blue: 146 / 255).opacity(0.18)))
            .fixedSize()
    }
}

/// 设计稿 .tg：38 × 22 的开关，打开时蓝色
struct SettingsSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() } } label: {
            Capsule()
                .fill(isOn ? Theme.accent : Color.white.opacity(0.18))
                .frame(width: 38, height: 22)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                        .padding(2)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "开" : "关")
    }
}

extension View {
    /// 设计稿 .grp：圆角 12，白 5% 底，白 6% 描边
    func settingsGroupBackground() -> some View {
        background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// 设置里的一组，行之间有分隔线
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                    row
                }
            }
        }
        .settingsGroupBackground()
    }
}

/// 一行（设计稿 .row：最小高 40，左边说明 13pt，小字 11.5pt）
struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    /// 这一版新增的项：名字后面带「新」（v0.7 设计稿 460）
    var isNew = false
    let note: LocalizedStringKey?
    @ViewBuilder let control: Control

    init(_ title: LocalizedStringKey, isNew: Bool = false, note: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.isNew = isNew
        self.note = note
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13)).foregroundStyle(.white)
                    if isNew { SettingsNewTag() }
                }
                if let note {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }
}

/// 设置窗口：用 AppKit 窗口承载，内容一直伸到标题栏下面，红绿灯放进侧边栏里
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var trafficLights: TrafficLightKeeper?

    /// 这个窗口是不是设置窗口（`KeyRouter` 判断按键发生在哪）
    func owns(_ w: NSWindow) -> Bool { w === window }

    /// 设置窗口不再是 key（⌘Tab 切走、点了主窗口、关窗口）：取消录键和确认框（KC-30）
    func windowDidResignKey(_ notification: Notification) {
        ShortcutRecorder.shared.cancel()
    }

    func windowWillClose(_ notification: Notification) {
        ShortcutRecorder.shared.cancel()
    }

    /// 打开设置并切到某一页
    func show(pane: SettingsView.Pane) {
        SettingsNavigation.shared.pane = pane
        show()
    }

    func show() {
        if window == nil {
            let size = SettingsView.size(for: SettingsNavigation.shared.pane)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            w.title = String(localized: "设置", comment: "设置窗口的标题（窗口菜单里显示）")
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(red: 0x1e / 255, green: 0x1e / 255, blue: 0x21 / 255, alpha: 1)
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.tabbingMode = .disallowed
            // SwiftUI 视图套一层普通 NSView：窗口大小由这里定，SwiftUI 不会再按“内容区 + 标题栏”把窗口撑高
            let hosting = NSHostingView(rootView: SettingsView(settings: AppSettings.shared, language: LanguageSettings.shared))
            hosting.sizingOptions = []
            let container = NSView(frame: NSRect(origin: .zero, size: size))
            hosting.frame = container.bounds
            hosting.autoresizingMask = [.width, .height]
            container.addSubview(hosting)
            w.contentView = container
            w.delegate = self
            // 内容伸到标题栏下面：整个窗口就是 820 × 760（按内容区创建会多出标题栏的高度）
            w.setFrame(NSRect(origin: .zero, size: Self.clamped(size, on: NSScreen.main)), display: false)
            w.center()
            window = w
            // 设计稿：红绿灯在侧边栏里，第一个距窗口左 24，中心距顶 28；系统挪动后自动摆回
            trafficLights = TrafficLightKeeper(window: w, left: 24, height: 56)
        } else if let window {
            fit(to: SettingsNavigation.shared.pane)
            _ = window
        }
        guard let window else { return }
        trafficLights?.place()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// 换页时调整窗口高度，左上角不动
    func fit(to pane: SettingsView.Pane) {
        guard let window else { return }
        let size = Self.clamped(SettingsView.size(for: pane), on: window.screen)
        guard window.frame.size != size else { return }
        var frame = window.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        if let visible = window.screen?.visibleFrame, frame.minY < visible.minY { frame.origin.y = visible.minY }
        window.setFrame(frame, display: true, animate: true)
    }

    /// 窗口上下至少离屏幕可用区域（去掉菜单栏和程序坞）的边多少
    nonisolated static let screenMargin: CGFloat = 20

    /// 设置窗口在矮屏幕上缩到放得下（负责人 2026-12-15 定）：屏幕可用高度（visibleFrame）放得下就照原高（760，文件格式页按内容），
    /// 放不下就缩到可用高度 − 40；再矮也不低于 minHeight。各页的内容区本来就能上下滚（快捷键页是表格滚，标题和底部一行不动）
    nonisolated static func fittedHeight(_ height: CGFloat, visibleHeight: CGFloat?) -> CGFloat {
        guard let visibleHeight, visibleHeight.isFinite, visibleHeight > 0 else { return height }
        return max(min(height, visibleHeight - screenMargin * 2), min(height, minHeight))
    }

    /// 缩到最矮：侧边栏（红绿灯、搜索框、五页）和快捷键页的标题、表头、底部一行加上几行表格还放得下
    nonisolated static let minHeight: CGFloat = 420

    private static func clamped(_ size: CGSize, on screen: NSScreen?) -> CGSize {
        CGSize(width: size.width, height: fittedHeight(size.height, visibleHeight: ShotHooks.screenHeight ?? screen?.visibleFrame.height))
    }


}
