import SwiftUI

/// 设置 › 快捷键（v0.8 画板 502–507）：能改的表。页标题和小字不动，表上下滚动，底部一行“改过 N 个键”“全部恢复默认…”固定在下面。
/// 每行显示什么由 `ShortcutTableModel` 算；录键、确认框由 `ShortcutRecorder` 管（确认框画在 `SettingsView` 最上层）
struct ShortcutsPane: View {
    @State private var store = KeymapStore.shared
    @State private var recorder = ShortcutRecorder.shared

    var body: some View {
        let keymap = store.keymap
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("快捷键")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Text("点按一个键可以改成别的键。改过的键是蓝色的，旁边的箭头可以改回默认。", comment: "设置 › 快捷键页标题下的小字（KC-T02）")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ShortcutTableModel.groups(keymap, layout: store.layout, phase: recorder.phase, notice: recorder.notice)) { group in
                        section(group.title) {
                            ForEach(group.rows) { ShortcutRowView(row: $0, recorder: recorder) }
                        }
                    }
                    section(String(localized: ShortcutGroup.unchangeable.title)) {
                        ForEach(Array(ShortcutTableModel.unchangeable.enumerated()), id: \.offset) { _, row in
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
                            .padding(EdgeInsets(top: 3, leading: 14, bottom: 3, trailing: 10))
                            .frame(minHeight: 32)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 12)
                // 点表以外的地方取消录键（KC-30）
                .background(Color.black.opacity(0.001).onTapGesture { recorder.cancel() })
            }
            .scrollIndicators(.automatic)
            footer(keymap)
                .padding(.horizontal, 28)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.opacity(0.001).onTapGesture { recorder.cancel() })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 4)
            SettingsGroup { content() }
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
            Button { recorder.askRestoreAll() } label: { Text("全部恢复默认…", comment: "设置 › 快捷键页底部按钮（KC-T29）") }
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
