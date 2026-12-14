import AppKit
import SwiftUI

/// 「设置 › 通用」里的「常用文件夹」一组（v0.7 D4-1，设计稿 461，TF-01 至 TF-18、TF-99）：
/// 组标题「常用文件夹」+ 右边「最多 3 个」；每个文件夹一行（图标、名字、路径、键帽、「更改…」「移除」）；
/// 没满 3 个时最后一行是「还可以再添加 N 个」/「还没有常用文件夹」+「添加文件夹…」；组下面一段说明。
/// 添加、更改、移除都只改设置，不动磁盘上的任何东西（TF-75）；在不在只在后台查（不在主线程上碰可能断开的盘）
struct FavoriteFoldersSettings: View {
    @Bindable var settings: AppSettings
    /// 找不到的文件夹（路径）。设置窗口每次显示、每次变成当前窗口时重查（TF-16）
    @State private var missing: Set<String> = []
    /// 「“名字”是只读的，不能设为常用文件夹」出在哪一行下面（TF-99）；row 等于文件夹个数时是「添加文件夹…」那一行
    @State private var readOnlyNote: ReadOnlyNote?
    @State private var noteTask: Task<Void, Never>?

    private struct ReadOnlyNote: Equatable {
        let row: Int
        let text: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("常用文件夹", comment: "设置 › 通用：组标题（TF-T01）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text3)
                SettingsNewTag()
                Spacer(minLength: 8)
                Text("最多 3 个", comment: "设置 › 通用：常用文件夹组标题右边（TF-T02）")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text3)
            }
            .padding(.horizontal, 4)
            SettingsGroup {
                // v0.8：相对位置的块没有路径，按下标画（下标就是键帽的位置，FV-06、FV-46）
                ForEach(Array(settings.favoriteFolders.enumerated()), id: \.offset) { index, folder in
                    folderRow(index, folder)
                }
                if settings.favoriteFolders.count < FavoriteFolders.limit {
                    addRow
                }
            }
            Text("设好之后，“文件”菜单和右键菜单里可以直接移动、复制到这些文件夹，不用再选位置。按 ⌥1–⌥3 把当前这一张（图标视图里是选中的）移到第 1–3 个。",
                 comment: "设置 › 通用：常用文件夹组下面的说明（TF-T08）")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .task(id: settings.favoriteFolders) { await refreshMissing() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await refreshMissing() }
        }
    }

    /// 一个文件夹一行（TF-05 至 TF-08、TF-15）
    private func folderRow(_ index: Int, _ folder: FavoriteFolder) -> some View {
        let gone = folder.path.map(missing.contains) ?? false
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(gone ? Theme.text3 : .white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: folder.name)
                        .font(.system(size: 13))
                        .foregroundStyle(gone ? Theme.text3 : .white)
                        .lineLimit(1)
                    // 主目录写成 ~，等宽 11 号；放不下时从中间省略（TF-07）
                    Text(verbatim: folder.displayPath)
                        .font(Theme.mono(11, .regular))
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if gone {
                        warning(Text("找不到这个文件夹，它所在的磁盘可能没有接上。", comment: "设置：常用文件夹不在时路径下面的黄字（TF-T07）"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 键帽跟着行的位置走（TF-08）；找不到时变淡（TF-15）
                KeyCap(key: .text("⌥\(index + 1)"))
                    .opacity(gone ? 0.45 : 1)
                Button { choose(at: index) } label: { Text("更改…", comment: "设置：常用文件夹一行的按钮（TF-T03）") }
                    .buttonStyle(GrayButtonStyle())
                Button { remove(index) } label: { Text("移除", comment: "设置：常用文件夹一行的按钮（TF-T03）") }
                    .buttonStyle(GrayButtonStyle())
            }
            noteView(row: index)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
    }

    /// 最后一行：一个都没设时「还没有常用文件夹」（TF-02），设了 1、2 个时「还可以再添加 N 个」（TF-03）
    private var addRow: some View {
        let count = settings.favoriteFolders.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Group {
                    if count == 0 {
                        Text("还没有常用文件夹", comment: "设置：一个常用文件夹都没设（TF-T05）")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text2)
                    } else {
                        Text("还可以再添加 \(FavoriteFolders.limit - count) 个", comment: "设置：还能再加几个常用文件夹（TF-T06）")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.text3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { choose(at: nil) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                        Text("添加文件夹…", comment: "设置：添加常用文件夹的按钮（TF-T04）")
                    }
                }
                .buttonStyle(GrayButtonStyle())
            }
            noteView(row: count)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func noteView(row: Int) -> some View {
        if let note = readOnlyNote, note.row == row {
            warning(Text(verbatim: note.text))
                .transition(.opacity)
        }
    }

    /// 黄色小字，前面带警告图标（TF-15、TF-99）
    private func warning(_ text: Text) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10, weight: .semibold))
            text.font(.system(size: 11.5))
        }
        .foregroundStyle(Theme.yellow)
    }

    // MARK: - 操作

    /// 「添加文件夹…」（index 为 nil）或「更改…」：系统的选择文件夹面板，只能选一个文件夹，可以新建（TF-09）。
    /// 选好后先校验：重复的不加（TF-12），不能写的不加并在这一行下面出黄字 4 秒（TF-99）
    private func choose(at index: Int?) {
        clearNote()
        guard let url = pickFolder() else { return }
        switch FavoriteFolders.setting(url, at: index, in: settings.favoriteFolders) {
        case .added(let list):
            if list != settings.favoriteFolders { settings.favoriteFolders = list }
        case .readOnly(let name):
            showNote(row: index ?? settings.favoriteFolders.count,
                     text: String(localized: "“\(name)”是只读的，不能设为常用文件夹", comment: "设置：选的文件夹不能写（TF-T28）；%@ 是文件夹名"))
        case .duplicate, .full:
            break
        }
    }

    /// 「移除」：立即消失、不弹确认，后面的往前补（TF-13）。磁盘上的文件夹不动
    private func remove(_ index: Int) {
        clearNote()
        settings.favoriteFolders = FavoriteFolders.removing(index, from: settings.favoriteFolders)
    }

    private func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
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

    /// 后台查每个文件夹在不在（TF-15、TF-16）
    private func refreshMissing() async {
        let list = settings.favoriteFolders
        let states = await Task.detached(priority: .utility) { list.map { FavoriteFolders.state(of: $0) } }.value
        guard list == settings.favoriteFolders else { return }
        missing = Set(zip(list, states).filter { $0.1 == .missing }.compactMap(\.0.path))
    }
}
