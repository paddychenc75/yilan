import AppKit
import SwiftUI

/// 「设置 › 通用」里的「常用文件夹」一组（v0.8 画板 533、534，spec FV-01 至 FV-47；技术方案第三部分 2.8）。
/// 组标题「常用文件夹」+ 右边「最多 3 个」；每个常用文件夹一块（块与块之间一条分隔线）：
/// ① 键帽 → 位置的种类 → 固定的：图标、名字、路径、「更改…」；相对位置：名字框；
/// ② 移动 / 复制 → 灰字说明 → 「移除」；③ 相对位置才有：「现在按：送到…」。
/// 没满 3 个时最后一行是「还可以再添加 N 个」/「还没有常用文件夹」+「添加…」；组下面一段说明。
/// 改动都立即生效（FV-14）；只改设置，不动磁盘上的任何东西（0.7 TF-75）；在不在、“现在按”的检查都在后台（DiskQueues）查
struct FavoriteFoldersSettings: View {
    @Bindable var settings: AppSettings
    /// 主窗口的模型：读当前文件夹（FV-36 至 FV-40）
    var browser: BrowserModel

    /// 名字框、草稿的状态（纯逻辑在 FavoriteSettingsEditor）
    @State private var editor = FavoriteSettingsEditor()
    /// 固定文件夹的样子（路径 → 在不在、路径写法），后台查（FV-18、FV-24）；查出来之前用 0.7 的「~/…」写法
    @State private var fixedLooks: [String: FavoriteFolders.FixedLook] = [:]
    /// 「现在按」那一行的后台检查结果（按这一块的种类、名字和当前文件夹记，换了就不算，FV-38、FV-39）
    @State private var checks: [String: FavoriteCheck] = [:]
    /// 「“名字”是只读的，不能设为常用文件夹」出在哪一块下面（0.7 TF-99）
    @State private var readOnlyNote: ReadOnlyNote?
    @State private var noteTask: Task<Void, Never>?
    /// 选择文件夹面板开着或选好后正在后台检查：弹出按钮、「更改…」变灰，不会叠出第二次（技术方案 2.8）
    @State private var picking = false
    /// 要把光标放进第几块的名字框
    @State private var focus = FocusRequest()
    @State private var nav = SettingsNavigation.shared
    private var keys = KeymapStore.shared

    init(settings: AppSettings, browser: BrowserModel) {
        self.settings = settings
        self.browser = browser
    }

    private struct ReadOnlyNote: Equatable {
        let row: Int
        let text: String
    }

    private struct FocusRequest: Equatable {
        var row = -1
        var serial = 0
        var selectAll = false
    }

    private var list: [FavoriteFolder] { settings.favoriteFolders }
    /// 画出来的块数：设置里的 + 草稿
    private var rowCount: Int { list.count + (editor.draft == nil ? 0 : 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("常用文件夹", comment: "设置 › 通用：组标题（TF-T01）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 8)
                Text("最多 3 个", comment: "设置 › 通用：常用文件夹组标题右边（TF-T02）")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text3)
            }
            .padding(.horizontal, 4)
            SettingsGroup {
                // 按下标画：下标就是键帽的位置（FV-06、FV-46）；草稿画在最后，下标就是它加进设置后的位置，
                // 名字第一次合法、加进设置时名字框不重建，光标不丢
                ForEach(0..<rowCount, id: \.self) { index in
                    block(index)
                }
                if rowCount < FavoriteFolders.limit {
                    addRow
                }
            }
            Text("按 ⌥1–⌥3 把当前这一张（图标视图里是选中的）送到第 1–3 个。“当前文件夹里的”“当前文件夹旁边的”跟着你正在看的文件夹走，没有这个文件夹时第一次送会建好。",
                 comment: "设置 › 通用：常用文件夹组下面的说明（FV-T08）；⌥1–⌥3 不跟着改键变（KC-171）")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.text3)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .task(id: list) { await refreshFixed() }
        .task(id: NowKey(list: list, current: browser.folderURL)) { await refreshChecks() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await refreshFixed() }
        }
        // 离开这一页：换到设置的别的页、关掉设置窗口（设置窗口是复用的，关窗时视图不会消失），FV-12、FV-32
        .onChange(of: nav.pane) { leavePage() }
        .onDisappear { leavePage() }
        .onAppear { applyShotSeed() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, SettingsWindow.shared.owns(window) { leavePage() }
        }
    }

    // MARK: - 一块

    @ViewBuilder
    private func block(_ index: Int) -> some View {
        let isDraft = index >= list.count
        if let slot = isDraft ? editor.draft : list[index] {
            let look = slot.path.flatMap { fixedLooks[$0] }
            let gone = slot.place == .fixed && look?.missing == true
            let problem = isDraft ? editor.draftProblem(in: list) : editor.problem(at: index, in: list)
            VStack(alignment: .leading, spacing: 8) {
                // ① 键帽 → 种类 → 名字框或固定的文件夹（FV-03）
                HStack(spacing: 8) {
                    FavoriteKeyCap(stroke: keys.keymap.primaryKey(for: .favorite(index)), layout: keys.layout)
                        .opacity(gone ? 0.45 : 1)
                    SettingsMenu(selection: Binding(get: { slot.place }, set: { changePlace($0, row: index) }),
                                 options: [(.fixed, "固定的文件夹"), (.inside, "当前文件夹里的"), (.beside, "当前文件夹旁边的")])
                        .disabled(picking)
                    if slot.place == .fixed {
                        fixedFolder(slot, look: look, gone: gone)
                        Button { pickFixed(row: index) } label: { Text("更改…", comment: "设置：常用文件夹一行的按钮（TF-T03）") }
                            .buttonStyle(GrayButtonStyle(enabled: !picking))
                            .disabled(picking)
                    } else {
                        FolderNameField(text: nameBinding(index), invalid: problem != nil,
                                        focusToken: focus.row == index ? focus.serial : 0,
                                        selectAllOnFocus: focus.selectAll,
                                        accessibilityLabel: String(localized: "名字", comment: "读屏：常用文件夹的名字框"))
                    }
                }
                // ①下 红字名字问题（FV-28 至 FV-30）、黄字找不到（FV-24）、黄字只读（0.7 TF-99）
                if let problem {
                    Text(verbatim: Self.problemText(problem))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Self.red)
                        .padding(.leading, 38)
                }
                if gone {
                    warning(Text("找不到这个文件夹，它所在的磁盘可能没有接上。", comment: "设置：常用文件夹不在时路径下面的黄字（TF-T07）"))
                        .padding(.leading, 38)
                }
                noteView(row: index)
                // ② 移动 / 复制 → 灰字 → 移除（FV-04、FV-33、FV-34）
                HStack(spacing: 8) {
                    SettingsSegmented(selection: Binding(get: { slot.mode }, set: { changeMode($0, row: index) }),
                                      options: [(.move, "移动"), (.copy, "复制")])
                    Group {
                        if slot.mode == .move {
                            Text("送过去后原处就没有了，能撤销", comment: "设置：常用文件夹的方式是移动时的灰字（FV-T05）")
                        } else {
                            Text("原处的照片留着，不能撤销", comment: "设置：常用文件夹的方式是复制时的灰字（FV-T06）")
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .fixedSize()
                    Spacer(minLength: 8)
                    Button { remove(index) } label: { Text("移除", comment: "设置：常用文件夹一行的按钮（TF-T03）") }
                        .buttonStyle(GrayButtonStyle())
                }
                .padding(.leading, 38)
                // ③ 相对位置才有：现在按会送到哪（FV-05、FV-36 至 FV-45）
                if !isDraft, let line = nowLine(index, slot) {
                    Text(verbatim: line)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(line)
                        .padding(.leading, 38)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    /// 固定的文件夹：图标（15，强调色）、名字（12.5 中等）、路径（等宽 11，t3，中间省略，悬停完整路径），FV-17、FV-18、FV-24
    private func fixedFolder(_ slot: FavoriteFolder, look: FavoriteFolders.FixedLook?, gone: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 13))
                .foregroundStyle(gone ? Theme.text3 : Theme.accent)
                .frame(width: 15, height: 15)
            Text(verbatim: slot.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(gone ? Theme.text3 : .white)
                .lineLimit(1)
                .fixedSize()
            Text(verbatim: look?.breadcrumb ?? slot.displayPath)
                .font(Theme.mono(11, .regular))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(slot.displayPath)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 最后一行：一个都没设时「还没有常用文件夹」（0.7 TF-02），设了 1、2 个时「还可以再添加 N 个」（FV-07、FV-08）。
    /// 草稿也占一个位置：有草稿时少算一个，满 3 块不再有这一行
    private var addRow: some View {
        let count = rowCount
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Group {
                    if count == 0 {
                        Text("还没有常用文件夹", comment: "设置：一个常用文件夹都没设（TF-T05）")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text2)
                    } else {
                        Text("还可以再添加 \(FavoriteFolders.limit - count) 个", comment: "设置：还能再加几个常用文件夹（TF-T06）")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { add() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                        Text("添加…", comment: "设置：添加常用文件夹的按钮（FV-T07，取代 0.7 的“添加文件夹…”）")
                    }
                }
                .buttonStyle(GrayButtonStyle())
            }
            noteView(row: rowCount)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func noteView(row: Int) -> some View {
        if let note = readOnlyNote, note.row == row {
            warning(Text(verbatim: note.text))
                .padding(.leading, row < rowCount ? 38 : 0)
                .transition(.opacity)
        }
    }

    /// 黄色小字，前面带警告图标（0.7 TF-15、TF-99）
    private func warning(_ text: Text) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10, weight: .semibold))
            text.font(.system(size: 11.5))
        }
        .foregroundStyle(Theme.yellow)
    }

    /// 设计稿 .er8 的红字
    private static let red = Color(red: 1, green: 138 / 255, blue: 128 / 255)

    /// 名字问题的说明（FV-27 至 FV-30）：和新建文件夹对话框同一批说明，“/”“:”、空的、重复用这一部分自己的（FV-T16 至 FV-T18）
    nonisolated static func problemText(_ problem: FavoriteNameProblem) -> String {
        switch problem {
        case .rule(.invalidCharacter):
            String(localized: "名字里不能有“/”或“:”。只能填一层名字。", comment: "设置：常用文件夹名字红字（FV-T16）")
        case .rule(.empty):
            String(localized: "名字不能空着。", comment: "设置：常用文件夹名字红字，空的（FV-T17）")
        case .rule(.leadingDot):
            String(localized: "以“.”开头的文件夹会被隐藏，换一个名字。", comment: "新建文件夹对话框说明：名字以“.”开头（NF-T11）")
        case .rule(.tooLong):
            String(localized: "名字太长了。", comment: "新建文件夹对话框说明：名字太长（NF-T12）")
        case .rule(.duplicateFolder), .rule(.duplicateFile):
            // 常用文件夹的名字不和磁盘上的比（existing 为空），走不到这里
            String(localized: "名字不能空着。", comment: "设置：常用文件夹名字红字，空的（FV-T17）")
        case .duplicate(let other):
            String(localized: "和第 \(other + 1) 个重复了。", comment: "设置：常用文件夹名字红字，和别的重复（FV-T18）；%lld 是第几个")
        }
    }

    // MARK: - 「现在按」那一行（FV-36 至 FV-45）

    private struct NowKey: Equatable {
        let list: [FavoriteFolder]
        let current: URL?
    }

    private static func checkKey(_ slot: FavoriteFolder, _ current: URL) -> String {
        "\(slot.place.rawValue)\u{0}\(slot.relativeName ?? "")\u{0}\(current.standardizedFileURL.path)"
    }

    private func nowLine(_ index: Int, _ slot: FavoriteFolder) -> String? {
        let current = browser.folderURL
        let check = current.flatMap { checks[Self.checkKey(slot, $0)] }
        return FavoriteFolders.nowLine(slot, current: current, check: check,
                                       editingInvalid: editor.isInvalid(at: index, in: list))
    }

    /// 每块相对位置在后台查一次（和按键送出时第 6 步同一个检查，只看不写，技术方案 2.3）；
    /// 换了文件夹、改了名字或种类，这个任务被取消重来，旧的结果不用（FV-39）
    private func refreshChecks() async {
        guard let current = browser.folderURL else { return }
        for slot in list where slot.place != .fixed {
            let key = Self.checkKey(slot, current)
            guard checks[key] == nil, let target = FavoriteTarget.resolve(slot, current: current), target.isRelative else { continue }
            let result = await DiskQueues.shared.run(for: current) { FavoriteFolders.check(slot, target: target, current: current) }
            guard !Task.isCancelled else { return }
            checks[key] = result
        }
        // 用不着的旧结果去掉
        let live = Set(list.filter { $0.place != .fixed }.map { Self.checkKey($0, current) })
        checks = checks.filter { live.contains($0.key) }
    }

    /// 固定的文件夹在不在、路径写法（FV-18、FV-24）：每个文件夹在它自己的卷队上查，一个卡住不拖别的
    private func refreshFixed() async {
        let slots = list.filter { $0.place == .fixed && $0.path != nil }
        await withTaskGroup(of: (String, FavoriteFolders.FixedLook?).self) { group in
            for slot in slots {
                guard let path = slot.path, let url = slot.fixedURL else { continue }
                group.addTask { (path, await DiskQueues.shared.run(for: url, priority: .utility) { FavoriteFolders.fixedLook(slot) }) }
            }
            for await (path, look) in group {
                if let look, fixedLooks[path] != look { fixedLooks[path] = look }
            }
        }
    }

    // MARK: - 操作

    private func nameBinding(_ index: Int) -> Binding<String> {
        Binding(get: {
            index < list.count ? editor.text(at: index, in: list) : editor.draftText
        }, set: { raw in
            var next = list
            if index < next.count {
                editor.type(raw, at: index, in: &next)
            } else {
                editor.typeDraft(raw, in: &next)
            }
            if next != list { settings.favoriteFolders = next }
        })
    }

    /// 「添加…」：加一块草稿、光标进名字框；已有草稿时只把光标放回去（FV-10、FV-11）
    private func add() {
        clearNote()
        switch editor.add(savedCount: list.count) {
        case .newDraft, .focusDraft: requestFocus(row: list.count, selectAll: false)
        case .full: break
        }
    }

    private func requestFocus(row: Int, selectAll: Bool) {
        focus = FocusRequest(row: row, serial: focus.serial + 1, selectAll: selectAll)
    }

    /// 换种类（FV-19 至 FV-22）
    private func changePlace(_ place: FavoriteFolder.Place, row index: Int) {
        clearNote()
        var next = list
        let outcome = index < list.count ? editor.setPlace(place, at: index, in: &next) : editor.setDraftPlace(place, in: &next)
        if next != list { settings.favoriteFolders = next }
        switch outcome {
        case .needsFolder:
            pickFixed(row: index)
        case .switched(let selectName):
            // 从固定的换成相对位置：光标进名字框，预填的名字全选（FV-20）
            if selectName { requestFocus(row: index, selectAll: true) }
        case .unchanged:
            break
        }
    }

    /// 移动 / 复制（FV-33、FV-35）：立即生效，不弹确认
    private func changeMode(_ mode: FavoriteFolder.Mode, row index: Int) {
        clearNote()
        if index < list.count {
            guard list[index].mode != mode else { return }
            settings.favoriteFolders[index].mode = mode
        } else {
            editor.setDraftMode(mode)
        }
    }

    /// 「移除」：立即消失、不弹确认，后面的往前补（FV-46）。磁盘上的文件夹不动
    private func remove(_ index: Int) {
        clearNote()
        if index < list.count {
            editor.removed(at: index)
            settings.favoriteFolders = FavoriteFolders.removing(index, from: list)
        } else {
            editor.removeDraft()
        }
    }

    /// 选固定的文件夹：「更改…」、从相对位置换成固定的而没记过（FV-19、FV-23）。
    /// 取消：什么都不变（种类没改过，弹出按钮自然还是原来那一项）。选好后在那个文件夹的卷队上检查（0.7 TF-12、TF-99），
    /// 不过也什么都不变，只读的在这一块下面出黄字
    private func pickFixed(row index: Int) {
        clearNote()
        guard !picking else { return }
        picking = true
        guard let url = pickFolder() else {
            picking = false
            return
        }
        let before = list
        let isDraft = index >= before.count
        let at: Int? = isDraft ? nil : index
        Task {
            let result = await DiskQueues.shared.run(for: url) { FavoriteFolders.setting(url, at: at, in: before) }
            picking = false
            // 查的时候设置被别处改过（边栏里设了常用文件夹）：这次不算
            guard before == list else { return }
            switch result {
            case .added(let next):
                if isDraft {
                    guard editor.draft != nil else { return }
                    settings.favoriteFolders = editor.draftBecameFixed(next)
                } else {
                    editor.forget(at: index)
                    if next != list { settings.favoriteFolders = next }
                }
            case .readOnly(let name):
                showNote(row: index, text: String(localized: "“\(name)”是只读的，不能设为常用文件夹",
                                                  comment: "设置：选的文件夹不能写（TF-T28）；%@ 是文件夹名"))
            case .duplicate, .full:
                break
            }
        }
    }

    private func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 截图：换成 `--shot-favorites-seed` 的几个，`--shot-favorites-edit` 在名字框里打字（技术方案第三部分 6.4）
    private func applyShotSeed() {
        guard !Self.shotSeeded else { return }
        Self.shotSeeded = true
        if let seeded = ShotHooks.seededFavorites(), seeded != list { settings.favoriteFolders = seeded }
        guard let edit = ShotHooks.favoritesEdit, let colon = edit.firstIndex(of: ":"),
              let index = Int(edit[..<colon]), index < list.count else { return }
        var next = list
        editor.type(String(edit[edit.index(after: colon)...]), at: index, in: &next)
        if next != list { settings.favoriteFolders = next }
        requestFocus(row: index, selectAll: false)
    }

    @MainActor private static var shotSeeded = false

    private func leavePage() {
        guard editor != FavoriteSettingsEditor() else { return }
        editor.leave()
    }

    private func showNote(row: Int, text: String) {
        withAnimation(.easeOut(duration: 0.15)) { readOnlyNote = ReadOnlyNote(row: row, text: text) }
        noteTask?.cancel()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { readOnlyNote = nil }
        }
    }

    private func clearNote() {
        noteTask?.cancel()
        readOnlyNote = nil
    }
}

/// 常用文件夹那一块的键帽（FV-06）：这个位置此刻的键（第一部分的按键数据，改过就是改过的）；
/// 没有键时是「未设置」的样子（透明底、虚线框、灰字，同「设置 › 快捷键」，KC-06 ④）。最小宽 30、文字居中（设计稿 .fv8 .kc）
struct FavoriteKeyCap: View {
    let stroke: KeyStroke?
    let layout: KeyLayout

    var body: some View {
        Group {
            if let stroke {
                Text(verbatim: stroke.label(in: layout))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
            } else {
                Text("未设置", comment: "没有键的键帽（KC-T07）")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .frame(minWidth: 30, minHeight: 22, maxHeight: 22)
        .background {
            if stroke != nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.1))
            }
        }
        .overlay {
            if stroke != nil {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stroke.map { Text(verbatim: $0.label(in: layout)) } ?? Text("未设置", comment: "没有键的键帽（KC-T07）"))
    }
}
