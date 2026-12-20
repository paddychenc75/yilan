import SwiftUI

/// 设置 › 快捷键（v0.8 画板 502–507）：能改的表。页标题和小字不动，表上下滚动，底部一行“改过 N 个键”“全部恢复默认…”固定在下面。
/// 每行显示什么由 `ShortcutTableModel` 算；录键、确认框由 `ShortcutRecorder` 管（确认框画在 `SettingsView` 最上层）
struct ShortcutsPane: View {
    @State private var store = KeymapStore.shared
    @State private var recorder = ShortcutRecorder.shared
    /// 表外面那层和表里内容的宽度：“始终显示滚动条”时滚动条占掉右边一条，两者相差的就是滚动条宽
    @State private var scrollWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0

    /// 滚动条占掉的宽度（悬浮的滚动条是 0）。表的右边距减去这么多，让表和底部一行仍旧右边对齐、宽度和设计稿一样，
    /// 滚动条落在原来的右边距里（画板 502 的滚动条本来就画在表右边的空白里）
    private var scrollerInset: CGFloat { max(0, scrollWidth - contentWidth) }

    var body: some View {
        let keymap = store.keymap
        VStack(alignment: .leading, spacing: 12) {
            // 设计稿 h1：标题一行高 28，小字行高 18（12pt × 1.5）、上面空 4，下面再空 2（表从窗口顶 86 开始）
            VStack(alignment: .leading, spacing: 4) {
                Text("快捷键")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(height: 28)
                // 2026-12-20 画板 567 改了这句（KC-218、KC-T54）
                Text(verbatim: ShortcutTableModel.headerText)
                    .font(.system(size: 12))
                    .lineSpacing(12 * 0.5 - 2.3)
                    .padding(.vertical, (12 * 0.5 - 2.3) / 2)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 21)   // 量过：SwiftUI 的标题字形比网页里低 1 点，顶部少空 1 点后和设计稿对齐
            .padding(.bottom, 2)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ShortcutTableModel.groups(keymap, layout: store.layout, phase: recorder.phase, notice: recorder.notice)) { group in
                        section(group.title) {
                            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                                // 分隔线画在行里（设计稿 .row+.row 的上边线算在 32 高里）；上一行下面有说明行时不画（说明行后面不是 .row）
                                ShortcutRowView(row: row, recorder: recorder,
                                                separated: index > 0 && group.rows[index - 1].line == nil)
                            }
                        }
                        .id(String(describing: group.id))
                    }
                    section(String(localized: ShortcutGroup.unchangeable.title)) {
                        ForEach(Array(ShortcutTableModel.unchangeable.enumerated()), id: \.offset) { index, row in
                            HStack(spacing: 5) {
                                Text(verbatim: row.name)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.text3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(row.keys, id: \.self) { key in
                                    KeyCap(text: key, style: .fixed, minWidth: 24)
                                        .help(Text(verbatim: ShortcutTableModel.fixedHelp))
                                        .accessibilityLabel(Text("按键 \(key)，固定，不能改", comment: "读屏：固定键（KC-T33）"))
                                }
                            }
                            .padding(EdgeInsets(top: index > 0 ? 4 : 3, leading: 14, bottom: 3, trailing: 10))
                            .frame(minHeight: 32)
                            .overlay(alignment: .top) { if index > 0 { ShortcutRowView.separator } }
                        }
                    }
                    .id(String(describing: ShortcutGroup.unchangeable))
                }
                .padding(.leading, 28)
                .padding(.trailing, max(0, 28 - scrollerInset))
                .padding(.bottom, 12)
                // 点表以外的地方取消录键（KC-30）
                .background(Color.black.opacity(0.001).onTapGesture { recorder.cancel() })
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
            }
            .scrollIndicators(.automatic)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { scrollWidth = $0 }
            // 截图：`--shot-keys-scroll=folders` 把表滚到这一组（画板 507；Release 里这个参数总是空的）
            .task {
                guard let target = ShotHooks.keysScroll else { return }
                try? await Task.sleep(for: .milliseconds(300))
                proxy.scrollTo(target, anchor: .top)
            }
            }
            footer(keymap)
                .padding(.horizontal, 28)
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.opacity(0.001).onTapGesture { recorder.cancel() })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 设计稿 .k8g .mhead：11pt，一行高 16
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .frame(height: 16)
                .padding(.horizontal, 4)
            // 设计稿 .grp：1 点的边框在行外面，行之间的分隔线由各行自己画
            VStack(spacing: 0) { content() }
                .padding(1)
                .settingsGroupBackground()
        }
    }

    /// 底部（KC-14、KC-15）：左边“改过 N 个键”（一个都没改过时不写），右边“全部恢复默认…”（没改过时灰）
    private func footer(_ keymap: Keymap) -> some View {
        HStack(spacing: 10) {
            let n = keymap.changedCount
            if n > 0 {
                Text("改过 \(n) 个键", comment: "设置 › 快捷键页底部（KC-T28）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 0)
            Button { recorder.askRestoreAll() } label: { Text("全部恢复默认", comment: "设置 › 快捷键页底部按钮（KC-T29）") }
                .buttonStyle(GrayButtonStyle(height: 26, fontSize: 12, enabled: keymap.hasChanges))
                .disabled(!keymap.hasChanges)
        }
        .padding(.top, 4)
    }
}

/// 设置窗口最上层的确认框（KC-58）：压暗其余部分，点不动
struct ShortcutDialogLayer: View {
    @State private var store = KeymapStore.shared
    @State private var recorder = ShortcutRecorder.shared

    var body: some View {
        if let text {
            ZStack {
                Color.black.opacity(0.38).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                ShortcutDialog(text: text, onCancel: { recorder.cancelDialog() }, onConfirm: { recorder.confirm() })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)   // 在整个设置窗口居中（画板 504、506）
            }
        }
    }

    private var text: ShortcutTableModel.DialogText? {
        switch recorder.phase {
        case .pendingConflict(let a, _, let stroke, let info, _):
            ShortcutTableModel.conflictText(stroke, for: a, info: info, keymap: store.keymap, layout: store.layout)
        case .pendingRestore(let a, let steps, let index) where steps.indices.contains(index):
            ShortcutTableModel.conflictText(steps[index].stroke, for: a, info: steps[index].info, keymap: store.keymap, layout: store.layout)
        case .confirmingRestoreAll:
            ShortcutTableModel.restoreAllText(store.keymap)
        default:
            nil
        }
    }
}
