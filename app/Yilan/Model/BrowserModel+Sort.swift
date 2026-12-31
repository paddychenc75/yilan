import Foundation

/// 排序的状态（v0.7 B8，技术方案第三部分 3.3.2 至 3.3.4）：
/// 全局排序与分组记在本机偏好。拍摄时间读完时一次排好，保留原有焦点与选择。
/// 三个入口共用的菜单清单、计数旁的标记。排序只改 allItems 的顺序，「前面 / 后面 / 相邻」都建在它上面（ST-10、ST-11）
extension BrowserModel {
    /// 列表现在实际的顺序：在等拍摄信息读完时是暂时保持的那个，否则是用户选的。C 的列表生成只用它
    var listSortOrder: ItemSortOrder { sortHeldOrder ?? sortOrder }

    /// 当前排序和默认排序方式不一样（方式或方向任何一个不同）：计数胶囊带标记（ST-38、ST-39、ST-46）。
    /// 等读完期间也按 sortOrder 判断（ST-48）
    var sortIsCustom: Bool { hasOpenedFolder && sortOrder != settings.defaultSort }

    /// 菜单栏「排序方式」能不能用：没打开文件夹时是灰的（ST-18）
    var canChangeSort: Bool { hasOpenedFolder }

    // MARK: - 打开文件夹、默认排序方式变了

    /// VA5-10、60–62。换目录只读共用设置，不再采用旧目录记录的排序。
    /// 在 adoptScannedFiles 里、第一次生成列表之前调；同一个文件夹重新扫描（同步）时不动。
    /// 按拍摄时间而还有没读到的：先按名称升序显示，读完一次排好（ST-24）
    func adoptFolderSort() {
        dateGrouping = settings.dateGrouping
        groupDate = settings.groupDate
        groupsNewestFirst = settings.groupsNewestFirst
        ratingSortDeferred = false
        sortOrder = settings.sortOverride ?? settings.defaultSort
        sortHeldByUser = false
        sortWaitToastSerial = nil
        sortHeldOrder = needsCaptureWait(for: sortOrder) ? .nameAscending : nil
    }

    /// 只有未覆盖排序时跟随默认值，当前文件不变，不显示提示条。
    func defaultSortChanged() {
        guard hasOpenedFolder, settings.sortOverride == nil, sortOrder != settings.defaultSort else { return }
        let before = listSortOrder
        sortOrder = settings.defaultSort
        if needsCaptureWait(for: sortOrder) {
            if sortHeldOrder == nil { sortHeldOrder = before }
            return
        }
        sortHeldOrder = nil
        sortHeldByUser = false
        if let serial = sortWaitToastSerial, toast?.serial == serial { hideToast() }
        sortWaitToastSerial = nil
        relayoutForSort()
    }

    // MARK: - 改排序（面板、菜单栏、空白处右键都到这里）

    /// 选择与默认相同的排序时清除覆盖，分组不变。
    func applySort(_ new: ItemSortOrder) {
        guard canChangeSort else { return }
        settings.sortOverride = new == settings.defaultSort ? nil : new
        let before = listSortOrder
        sortOrder = new
        ratingSortDeferred = false
        if needsCaptureWait(for: new) {
            // 读取中选了「拍摄时间」：列表保持现在的顺序，读完一次排好（ST-21）
            sortHeldOrder = before
            sortHeldByUser = true
            showSortWaitToast()
            return
        }
        // 等待期间改成别的：立即按新方式排，「正在读取…」换成这一条（ST-23）
        sortHeldOrder = nil
        sortHeldByUser = false
        sortWaitToastSerial = nil
        relayoutForSort()
        showToast(symbol: "", text: Self.sortedToastText(new.key), detail: Self.directionToastText(new), duration: 2)
    }

    /// 恢复默认排序只清除共享排序覆盖，不影响分组和各目录的浏览位置。
    func resetSortToDefault() {
        guard canChangeSort, sortIsCustom else { return }
        let target = settings.defaultSort
        settings.sortOverride = nil
        let before = listSortOrder
        sortOrder = target
        if needsCaptureWait(for: target) {
            sortHeldOrder = before
            sortHeldByUser = false   // 读完只重排，不再出「已按拍摄时间排序」：提示条已经是「已改回默认排序」
        } else {
            sortHeldOrder = nil
            sortHeldByUser = false
            relayoutForSort()
        }
        sortWaitToastSerial = nil
        showToast(symbol: "", text: String(localized: "已改回默认排序", comment: "点了计数旁的排序标记之后的提示条；后面接默认的排序方式名"),
                  detail: target.key.title, duration: 2)
    }

    /// 拍摄信息第一遍读完（finishFirstCapturePass 里）：等着的一次排好（ST-21、ST-22、ST-24）。
    /// 用户自己选的：提示条换成 ST-20 那一条；打开文件夹带来的：「正在读取…」直接收起
    func sortCaptureDidComplete() {
        guard sortHeldOrder != nil || groupsByCapture else { return }
        sortHeldOrder = nil
        relayoutForSort()
        if sortHeldByUser {
            showToast(symbol: "", text: Self.sortedToastText(sortOrder.key), detail: Self.directionToastText(sortOrder), duration: 2)
        } else if let serial = sortWaitToastSerial, toast?.serial == serial {
            hideToast()
        }
        sortHeldByUser = false
        sortWaitToastSerial = nil
    }

    /// 读完之后又读回来一批（新文件、改写的文件，ST-26）：按拍摄时间排着时挪到正确位置，当前文件不变
    func sortCaptureBatchDidArrive() {
        guard captureComplete, sortHeldOrder == nil,
              sortOrder.key == .captureTime || groupsByCapture else { return }
        rebuildList(keeping: current)
    }

    /// 第一遍读取的进度出来了（开始 0.3 秒后还没读完）：打开文件夹带来的等待这时才出「正在读取…」（ST-24：0.3 秒内读完的不出）
    func sortCaptureProgressDidAppear() {
        guard sortHeldOrder != nil, sortWaitToastSerial == nil else { return }
        showSortWaitToast()
    }

    // MARK: - 菜单（ST-13 至 ST-15、ST-17）

    /// 六种方式 + 分隔线 + 两个方向，当前的打勾。筛选面板底部的按钮、菜单栏「显示 › 排序方式」、
    /// 图标视图空白处的右键菜单共用这一份，三处读的都是 sortOrder，天然一致。不给快捷键（ST-16）
    func sortMenuItems() -> [FileMenuItem] {
        let current = sortOrder
        let enabled = canChangeSort
        var items = SortKey.allCases.map { key in
            FileMenuItem(kind: .action(.sort(current.switching(to: key))), title: key.title, enabled: enabled,
                         mark: key == current.key ? .all : nil)
        }
        items.append(.separator)
        for ascending in [true, false] {
            let order = ItemSortOrder(key: current.key, ascending: ascending)
            items.append(FileMenuItem(kind: .action(.sort(order)), title: Self.directionTitle(order), enabled: enabled,
                                      mark: ascending == current.ascending ? .all : nil))
        }
        return items
    }

    /// 菜单栏「显示」、空白处右键里那一项的名字（子菜单是 sortMenuItems）
    static var sortMenuTitle: String { String(localized: "排序方式", comment: "菜单栏「显示」、图标视图空白处右键：排序方式子菜单") }

    // MARK: - 计数旁的标记（ST-38 至 ST-47）

    /// 有标记时计数胶囊变成按钮：悬停提示写当前的排序和怎么改回（ST-40、ST-41），点一下改回默认
    var sortMark: SortMark? {
        guard sortIsCustom else { return nil }
        return SortMark(help: Self.sortMarkHelp(current: sortOrder, defaultSort: settings.defaultSort))
    }

    nonisolated static func sortMarkHelp(current: ItemSortOrder, defaultSort: ItemSortOrder) -> String {
        // 只有方向不同时，括号里再带上默认的方向（ST-41）
        let fallback = current.key == defaultSort.key
            ? String(localized: "\(defaultSort.key.title)，\(directionTitle(defaultSort))", comment: "计数胶囊提示里默认排序的方式和方向（只有方向不同时）")
            : defaultSort.key.title
        return String(localized: "按\(current.key.title)排序，\(directionTitle(current)) · 点按改回默认（\(fallback)）",
                      comment: "计数胶囊旁有排序标记时的悬停提示：当前方式、方向、默认的排序方式")
    }

    // MARK: - 文字

    /// 方向的名字（菜单、设置）：按名称时升序 / 降序，按时间时最早的在前 / 最新的在前（ST-02、ST-03）
    nonisolated static func directionTitle(_ order: ItemSortOrder) -> String {
        switch (order.key, order.ascending) {
        case (.name, true): String(localized: "sort.dir.ascending", defaultValue: "升序", comment: "排序方向（按名称）")
        case (.name, false): String(localized: "sort.dir.descending", defaultValue: "降序", comment: "排序方向（按名称）")
        case (.rating, true): String(localized: "低星在前")
        case (.rating, false): String(localized: "高星在前")
        case (_, true): String(localized: "sort.dir.oldest", defaultValue: "最早的在前", comment: "排序方向（按时间）")
        case (_, false): String(localized: "sort.dir.newest", defaultValue: "最新的在前", comment: "排序方向（按时间）")
        }
    }

    /// 提示条前半句「已按拍摄时间排序」（英文小写，和菜单里的词分开，ST-20）
    nonisolated static func sortedToastText(_ key: SortKey) -> String {
        switch key {
        case .name: String(localized: "已按名称排序", comment: "改排序后的提示条")
        case .captureTime: String(localized: "已按拍摄时间排序", comment: "改排序后的提示条")
        case .rating: String(localized: "已按星级排序")
        case .added: String(localized: "已按添加时间排序")
        case .created: String(localized: "已按创建时间排序")
        case .modified: String(localized: "已按修改时间排序", comment: "改排序后的提示条")
        }
    }

    /// 提示条后半句的方向（英文小写）
    nonisolated static func directionToastText(_ order: ItemSortOrder) -> String {
        switch (order.key, order.ascending) {
        case (.name, true): String(localized: "sort.toast.ascending", defaultValue: "升序", comment: "改排序后的提示条里的方向（英文小写）")
        case (.name, false): String(localized: "sort.toast.descending", defaultValue: "降序", comment: "改排序后的提示条里的方向（英文小写）")
        case (.rating, true): String(localized: "低星在前")
        case (.rating, false): String(localized: "高星在前")
        case (_, true): String(localized: "sort.toast.oldest", defaultValue: "最早的在前", comment: "改排序后的提示条里的方向（英文小写）")
        case (_, false): String(localized: "sort.toast.newest", defaultValue: "最新的在前", comment: "改排序后的提示条里的方向（英文小写）")
        }
    }

    // MARK: - 内部

    /// 按 order 排需不需要先等拍摄信息读完：按拍摄时间、第一遍还没读完、确实有没读到的
    private func needsCaptureWait(for order: ItemSortOrder) -> Bool {
        order.key == .captureTime && !captureComplete && !capturePending.isEmpty && !Perf.captureDisabled
    }

    /// 按新的顺序重排：大图视图里当前文件不变；图标视图里选中不变，滚到有焦点的那一项（ST-19、ST-22）
    private func relayoutForSort() {
        rebuildList(keeping: current)
        if isGrid, let focus = grid.focus { requestGridScroll(to: focus) }
    }

    /// 「正在读取拍摄信息，读完后按拍摄时间排序…」：一直显示到读完（别的提示条顶掉就不再补，技术方案第三部分 3.3.3）
    private func showSortWaitToast() {
        showToast(symbol: "", text: String(localized: "正在读取拍摄信息，读完后按拍摄时间排序…", comment: "按拍摄时间排序、拍摄信息还没读完时的提示条"),
                  duration: 24 * 3600)
        sortWaitToastSerial = toast?.serial
    }
}

/// 计数胶囊上的排序标记（ST-38）：悬停提示；点击由画的地方接到 resetSortToDefault
struct SortMark: Equatable {
    let help: String
}

extension SortKey {
    /// 设置页弹出菜单用的同一组词（ST-29）
    var resource: LocalizedStringResource {
        switch self {
        case .name: LocalizedStringResource("sort.key.name", defaultValue: "名称", comment: "排序方式")
        case .captureTime: LocalizedStringResource("sort.key.captureTime", defaultValue: "拍摄时间", comment: "排序方式（和信息面板的「拍摄时间 / Taken」分开）")
        case .rating: LocalizedStringResource("星级")
        case .added: LocalizedStringResource("sort.key.added", defaultValue: "添加时间", comment: "排序方式，加入所在目录的时间")
        case .created: LocalizedStringResource("sort.key.created", defaultValue: "创建时间", comment: "排序方式，文件系统创建日期")
        case .modified: LocalizedStringResource("sort.key.modified", defaultValue: "修改时间", comment: "排序方式（和信息面板的「修改时间 / Modified」分开）")
        }
    }
}
