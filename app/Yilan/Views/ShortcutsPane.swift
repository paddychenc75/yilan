import SwiftUI

/// 设置 › 快捷键（设计稿 08 · 设置 · 快捷键）：按 浏览 / 查看 / 文件 / 视频 分组，右边是键帽。数据在 `ShortcutCatalog`
struct ShortcutsPane: View {
    private var sections: [ShortcutCatalog.Section] { ShortcutCatalog.sections }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, 4)
                    SettingsGroup {
                        ForEach(section.rows) { row in
                            HStack(spacing: 12) {
                                Text(row.action)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                KeyCaps(keys: row.keys, separator: row.separator)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 4)
                            .frame(minHeight: 31)
                        }
                    }
                    ForEach(Array(section.notes.enumerated()), id: \.offset) { _, note in
                        Text(note)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
    }
}

/// 一组键帽（设计稿 .kcs：间距 4，“/”白 44% 11pt）
struct KeyCaps: View {
    let keys: [[ShortcutCatalog.Key]]
    var separator = "/"

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Text(verbatim: separator).font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
                ForEach(group, id: \.self) { KeyCap(key: $0) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: keys.map { $0.map(\.spoken).joined(separator: " ") }.joined(separator: " / ")))
    }
}

/// 一个键帽（设计稿 .kc：最小宽 22，高 22，左右 6，圆角 6，白 10% 底，白 8% 边，500 12pt）
struct KeyCap: View {
    let key: ShortcutCatalog.Key

    var body: some View {
        Group {
            switch key {
            case .text(let text):
                Text(verbatim: text).font(.system(size: 12, weight: .medium))
            case .symbol(let name, _):
                Image(systemName: name).font(.system(size: 10.5, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .frame(minWidth: 22, minHeight: 22, maxHeight: 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

private extension ShortcutCatalog.Key {
    var spoken: String {
        switch self {
        case .text(let text): text
        case .symbol(_, let label): label
        }
    }
}
