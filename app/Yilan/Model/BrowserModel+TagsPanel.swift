import Foundation

/// 「标签…」小面板（v0.6 TG9，设计稿 322 的 A）
extension BrowserModel {
    /// 面板里的一行
    struct TagsPanelRow: Equatable, Identifiable {
        let key: TagKey
        let name: String
        let color: TagColor?
        /// 第几种颜色（1–7，只有七种颜色有）
        let shortcut: Int?
        let mark: TagDotState.Mark
        /// 右边写的键：这种颜色的标签现在排在前面的键（默认 ⌃1–⌃7）；没有键不写（KC-139）
        var keyText: String? = nil
        var id: TagKey { key }
    }

    /// 七个颜色标签（系统语言默认名）+ 当前文件夹里用到过的自定义标签（按名字自然排序，TG9-02、TG9-03）
    var tagsPanelRows: [TagsPanelRow] {
        let single = gridTagsPanel.map { Set(displayedTags(for: $0.target).map(\.key)) }
        func mark(_ key: TagKey) -> TagDotState.Mark {
            guard let single else { return tagMark(key) }
            return single.contains(key) ? .all : .none
        }
        var rows = TagColor.displayOrder.enumerated().map { i, c in
            TagsPanelRow(key: .color(c), name: colorTagName(c), color: c, shortcut: i + 1, mark: mark(.color(c)),
                         keyText: keymapStore.keymap.primaryKey(for: .tag(i + 1))?.label(in: keymapStore.layout))
        }
        // 其余标签 = 自定义标签（带色的带它的色点，无色的空心圆圈）
        var others: [String: TagColor?] = [:]
        for list in tags.values {
            for tag in list where others[tag.name] == nil { if case .name = tag.key { others[tag.name] = .some(tag.color) } }
        }
        rows += others.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { TagsPanelRow(key: .name($0), name: $0, color: others[$0] ?? nil, shortcut: nil, mark: mark(.name($0))) }
        return rows
    }

    /// 面板标题右边「已有 N 个」：作用对象是一张时它的标签数（多选不写）
    var tagsPanelAppliedCount: Int? {
        let targets = gridTagsPanel.map { [$0.target] } ?? tagTargets
        guard targets.count == 1, let item = targets.first else { return nil }
        let n = displayedTags(for: item).count
        return n > 0 ? n : nil
    }

    /// 面板开着（只对打开时的那个作用对象算数：切换图片、选择变化就关，TG9-05）
    var tagsPanelOpen: Bool {
        guard let tagsPanelTargets else { return false }
        if let scope = gridTagsPanel {
            return isGrid && grid.selection == scope.selection && tagsPanelTargets == [scope.target.url]
                && items.contains(scope.target) && !isProtected(scope.target)
        }
        return tagsPanelTargets == tagTargets.map(\.url)
    }

    func openGridTagsPanel(for target: MediaItem) {
        guard withGridMenuTarget(target, { canEditTags }) == true else { return }
        closeCameraPreviewPopover()
        gridTagsPanel = (target, grid.selection)
        tagsPanelTargets = [target.url]
    }

    func openTagsPanel() {
        guard canEditTags else { return }
        closeCameraPreviewPopover()
        gridTagsPanel = nil
        tagsPanelTargets = tagTargets.map(\.url)
    }

    func closeTagsPanel() {
        gridTagsPanel = nil
        tagsPanelTargets = nil
    }

    /// 面板里点一行：打上或去掉，面板不关，可以连着点（TG9-04）
    func tagsPanelToggle(_ key: TagKey) {
        guard tagsPanelOpen else { return }
        if let scope = gridTagsPanel {
            withGridMenuTarget(scope.target) { toggleTag(key, source: .panel) }
        } else {
            toggleTag(key, source: .panel)
        }
    }
}

extension BrowserModel {
    /// 这两个弹层的键由 `handleKey` 管（打标签的单键、Esc），不转给弹层
    var popoverHandledByModel: Bool { tagsPanelOpen || cameraPreviewPopoverOpen }
}
