import AppKit
import SwiftUI

/// ⌃1–⌃7、⌃0 后的闪现（spec TG8-05、设计稿 320、321）
struct TagFlash: Equatable {
    /// 作用对象现在有的颜色（实心），其余是空心圈
    let present: Set<TagColor>
    /// 刚按的那个（放大带光晕）；⌃0 时 nil
    let pressed: TagColor?
    /// 右边的字
    let text: String
    let serial: Int
}

/// 标签操作从哪里来：决定反馈方式
enum TagSource: Equatable {
    /// 右键菜单的色点、菜单栏「文件 › 标签」
    case menu
    /// ⌃1–⌃7、⌃0：成功后闪现（TG8-05）
    case keyboard
    /// 「标签…」小面板
    case panel
    /// 信息面板里点 ×
    case infoPanel
}

/// 写访达标签（v0.6 TG2、TG3、TG5、TG7、TG8、TG9；写法见 Metadata/FinderTagWriter.swift）
extension BrowserModel {
    // MARK: - 能不能改、改谁

    /// 标签操作作用于哪些文件：图标视图多选时全部选中的，否则当前这一张（受保护的照片以后在这里排除，LK7）
    /// 受保护的不算（系统不让改锁定文件的标签，一览也不为此解锁，LK7）
    var tagTargets: [MediaItem] { handOffTargets.filter { !isProtected($0) } }

    /// 选中的里面受保护、这次不改的（LK7-03）
    var tagSkippedProtected: [MediaItem] { handOffTargets.filter(isProtected) }

    /// 作用对象全是受保护的：色点一排、「标签…」整排置灰，⌃ 快捷键出提示（LK7-01、LK7-04）
    var tagTargetsAllProtected: Bool { tagTargets.isEmpty && !handOffTargets.isEmpty }

    /// 受保护时打标签的说明（TX-G14，悬停提示和警告条）
    static var protectedTagHint: String {
        String(localized: "这张照片受保护，先在访达的“显示简介”里取消“已锁定”才能打标签", comment: "受保护的照片上打标签（TX-G14）")
    }

    /// 现在能不能改标签（TG8-03 的一部分；主窗口、文字焦点等按键条件在按键处理里另外判断）
    var canEditTags: Bool {
        has(.finderTagEditing) && !tagTargets.isEmpty && edit == nil && pendingDelete == nil
            && !batchRunning && !batchModalOpen && !tagWriteBusy
    }

    /// 某个标签在作用对象上的情况：全都有 / 一部分有 / 都没有（颜色按颜色号认）
    func tagMark(_ key: TagKey) -> TagDotState.Mark {
        // 勾和横线只按没保护的算；全是受保护的时按它们算（灰着的色点里已有的仍打勾，LK7-01、LK7-03）
        let targets = tagTargetsAllProtected ? handOffTargets : tagTargets
        guard !targets.isEmpty else { return .none }
        let having = targets.filter { (tags[$0.url] ?? []).contains { $0.key == key } }.count
        return having == 0 ? .none : having == targets.count ? .all : .some
    }

    /// 右键菜单色点一排、菜单栏「文件 › 标签」的七种颜色：红、橙、黄、绿、蓝、紫、灰（TG2-01）
    var tagDotStates: [TagDotState] {
        let enabled = canEditTags
        return TagColor.displayOrder.map { TagDotState(color: $0, mark: tagMark(.color($0)), enabled: enabled, name: colorTagName($0)) }
    }

    // MARK: - 名字

    /// 颜色标签的名字：固定用系统语言下的默认名（见 TagNaming；不跟一览界面语言，也不取文件夹里同颜色的自定义标签名）
    func colorTagName(_ color: TagColor) -> String { TagNaming.current.name(color) }

    /// 文件夹里这个自定义标签的颜色（第一次出现的那个；无色为 nil）
    func customTagColor(_ name: String) -> TagColor? {
        for list in tags.values { if let t = list.first(where: { $0.key == .name(name) }) { return t.color } }
        return nil
    }

    /// 显示名：颜色标签按上面的规则，自定义标签就是名字
    func tagDisplayName(_ key: TagKey) -> String {
        switch key {
        case .color(let c): colorTagName(c)
        case .name(let n): n
        }
    }

    // MARK: - 操作

    /// 打上或去掉一个标签（TG2-04、TG3-02、TG8-01）：作用对象全都有 → 全部去掉；否则给还没有的全部打上
    func toggleTag(_ key: TagKey, source: TagSource) {
        guard canEditTags else { return }
        let targets = tagTargets
        if tagMark(key) == .all {
            runTagEdits(targets.map { ($0, TagEdit.remove(key)) }, kind: .remove, key: key, source: source)
        } else {
            let raw: String
            switch key {
            case .color(let c): raw = FinderTagWriter.entry(name: colorTagName(c), color: c)
            // 自定义标签：用文件夹里这个标签的颜色（带色的自定义标签，如「代码」蓝色）
            case .name(let n): raw = FinderTagWriter.entry(name: n, color: customTagColor(n))
            }
            let lacking = targets.filter { !(tags[$0.url] ?? []).contains { $0.key == key } }
            runTagEdits(lacking.map { ($0, TagEdit.add(raw: raw, key: key)) }, kind: .add, key: key, source: source,
                        processed: targets.count)
        }
    }

    /// ⌃0：去掉全部标签（TG8-02）。一个标签都没有时没有任何反应
    func clearTags(source: TagSource) {
        guard canEditTags else { return }
        let targets = tagTargets.filter { !(tags[$0.url] ?? []).isEmpty }
        guard !targets.isEmpty else { return }
        runTagEdits(targets.map { ($0, TagEdit.clear) }, kind: .clear, key: nil, source: source, processed: tagTargets.count)
    }

    /// 信息面板里点 × 去掉这一个标签（TG9-07）：进撤销记录，不出提示条
    func removeTag(_ key: TagKey, from item: MediaItem) {
        guard has(.finderTagEditing), edit == nil, pendingDelete == nil, !batchRunning, !batchModalOpen, !tagWriteBusy else { return }
        runTagEdits([(item, .remove(key))], kind: .remove, key: key, source: .infoPanel)
    }

    /// 在后台逐个写（TG3-04），写完交回主线程：更新色点、进撤销记录、给反馈
    private func runTagEdits(_ edits: [(MediaItem, TagEdit)], kind: TagUndo.Kind, key: TagKey?, source: TagSource,
                             processed: Int? = nil) {
        let total = processed ?? edits.count
        // 多选里跳过的受保护文件（LK7-03）：有跳过的时一定出提示条写明
        let skipped = source == .infoPanel ? [] : tagSkippedProtected
        let multi = total > 1 || !skipped.isEmpty
        // 文件上已有的标签看不懂：不改，免得覆盖掉
        let blocked = edits.filter { unreadableTags.contains($0.0.url) }
        let work = edits.filter { !unreadableTags.contains($0.0.url) }.map { ($0.0.url, $0.1) }
        let name = key.map(tagDisplayName)
        tagWriteBusy = true
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> [(URL, Result<TagWriteResult, TagWriteError>)] in
                work.map { url, edit in
                    do { return (url, .success(try FinderTagWriter.apply(edit, to: url))) }
                    catch let e as TagWriteError { return (url, .failure(e)) }
                    catch { return (url, .failure(.refused(EIO))) }
                }
            }.value
            tagWriteBusy = false
            var written: [TagWriteResult] = []
            var failures: [TagWriteError] = Array(repeating: .unreadable, count: blocked.count)
            var updated = tags
            for (url, result) in outcome {
                switch result {
                case .success(let r):
                    updated[url] = r.tags
                    if r.changed { written.append(r) }
                case .failure(let e):
                    failures.append(e)
                }
            }
            tags = updated
            tagsDidChange()
            // 写失败的不进记录；一个都没写成功的不进记录（TG5-02）
            if !written.isEmpty { undoHistory.push(.tags(TagUndo(kind: kind, results: written))) }
            tagFeedback(kind: kind, name: name, key: key, source: source, total: total, multi: multi,
                        failures: failures, anyWritten: !written.isEmpty, skipped: skipped)
        }
    }

    private func tagFeedback(kind: TagUndo.Kind, name: String?, key: TagKey?, source: TagSource, total: Int, multi: Bool,
                             failures: [TagWriteError], anyWritten: Bool, skipped: [MediaItem] = []) {
        if !multi {
            // 单张：失败出警告条、不闪现（TG7-01、TG8-09）；成功只在按键时闪现，不出提示条（TG2-04、TG8-08）
            if let failure = failures.first { showTagProblem(failure); return }
            if source == .keyboard { flashTags(kind: kind, name: name, key: key, count: nil) }
            return
        }
        // 多选
        if failures.count >= total || (!anyWritten && !failures.isEmpty) {
            showTagProblem(failures.first ?? .refused(EIO))   // 全部写不进（TG7-04）
            return
        }
        let undo = String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接")
        if !failures.isEmpty {
            // 一部分写不进（TG7-03）；混有受保护的也接上后半句
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "\(total) 项里有 \(failures.count) 项所在的位置不能保存标签", comment: "多选打标签有一部分写不进（TX-G19）")
                          + Self.protectedTagTail(skipped),
                      detail: anyWritten ? undo : nil, action: anyWritten ? .undo : nil, tone: .warning, duration: 4)
        } else {
            var text: String = switch kind {
            case .add: String(localized: "已给 \(total) 项添加标签“\(name ?? "")”", comment: "多选打标签（TX-G10）；%1$lld 是数量，%2$@ 是标签名")
            case .remove: String(localized: "已移除 \(total) 项的标签“\(name ?? "")”", comment: "多选去标签（TX-G11）；%1$lld 是数量，%2$@ 是标签名")
            case .clear: String(localized: "已清除 \(total) 项的全部标签", comment: "多选 ⌃0（TX-G12）；%lld 是数量")
            }
            // 混有受保护的：后面加一句「N 张受保护的没有改」（TX-G15 至 TX-G18）
            text += Self.protectedTagTail(skipped)
            showToast(symbol: "tag", text: text, detail: anyWritten ? undo : nil, action: anyWritten ? .undo : nil, duration: 4)
        }
        if source == .keyboard { flashTags(kind: kind, name: name, key: key, count: total) }
    }

    /// 提示条后半句「，N 张受保护的没有改」（TX-G15 至 TX-G18）；含视频时说「项」。没有跳过的时是空的
    static func protectedTagTail(_ skipped: [MediaItem]) -> String {
        guard !skipped.isEmpty else { return "" }
        return skipped.contains { $0.kind == .video }
            ? String(localized: "，\(skipped.count) 项受保护的没有改", comment: "标签提示条后半句（TX-G18）；%lld 是数量")
            : String(localized: "，\(skipped.count) 张受保护的没有改", comment: "标签提示条后半句（TX-G15 至 TX-G17）；%lld 是数量")
    }

    /// 打不上标签时的提示（TG7-01、TG7-06）；同一种原因 10 秒内不重复（TG7-07）
    func showTagProblem(_ error: TagWriteError, now: Date = Date()) {
        let text: String
        switch error {
        case .refused, .unsupportedVolume:
            text = String(localized: "这个位置不能保存标签", comment: "TX-G13")
        case .vanished:
            text = String(localized: "无法保存标签：\(WallpaperError.vanished.reason)", comment: "TX-G21；%@ 是原因")
        case .mismatch:
            text = String(localized: "无法保存标签：\(String(localized: "保存后读回的标签不一致", comment: "TX-G22"))", comment: "TX-G21；%@ 是原因")
        case .unreadable:
            text = String(localized: "无法保存标签：\(String(localized: "这个文件上已有的标签看不懂", comment: "标签属性格式不认识时的原因（新拟）"))", comment: "TX-G21；%@ 是原因")
        }
        if let last = lastTagProblem, last.text == text, now.timeIntervalSince(last.at) < 10 { return }
        lastTagProblem = (text, now)
        showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
    }

    /// ⌃1–⌃7、⌃0（TG8-01 至 TG8-03）：主窗口在前、不在编辑、没有确认框和批量操作、不在简洁模式、筛选面板没开、有作用对象
    func tagShortcut(_ digit: Int) {
        guard has(.finderTagEditing), mainWindowIsKey, !filterPanelOpen else { return }
        // 作用对象全是受保护的：不改标签、不闪现，出警告条（LK7-01、LK7-04）
        if tagTargetsAllProtected, edit == nil, pendingDelete == nil, !batchRunning, !batchModalOpen {
            // 「受保护所以没做」统一用黄色小锁；三角留给真正的失败（同删除被拒绝）
            showToast(symbol: "lock", text: Self.protectedTagHint, tone: .warning, solid: true, duration: 4)
            return
        }
        guard canEditTags else { return }
        if digit == 0 {
            clearTags(source: .keyboard)
        } else if TagColor.displayOrder.indices.contains(digit - 1) {
            toggleTag(.color(TagColor.displayOrder[digit - 1]), source: .keyboard)
        }
    }

    // MARK: - 「标签…」面板（TG9，见 BrowserModel+TagsPanel）

    // MARK: - 闪现

    /// 按 ⌃ 键后的闪现（TG8-05）；跟随「评星时在画面上闪现星级」（TG8-06），和评星闪现互相替换（TG8-07）
    func flashTags(kind: TagUndo.Kind, name: String?, key: TagKey?, count: Int?) {
        guard settings.flashRatingOnStage, !hoveringVideoBar else { return }
        let present = Set(TagColor.allCases.filter { tagMark(.color($0)) != .none })
        let text: String
        switch (kind, count) {
        case (.add, nil): text = name ?? ""
        case (.remove, nil): text = String(localized: "已移除 \(name ?? "")", comment: "标签闪现：去掉（TX-G23）")
        case (.clear, nil): text = String(localized: "已清除标签", comment: "标签闪现：⌃0（TX-G24）")
        case (.add, let n?): text = String(localized: "\(name ?? "") · \(n) 项", comment: "标签闪现：多选打上（TX-G25）；%1$@ 是标签名，%2$lld 是数量")
        case (.remove, let n?): text = String(localized: "已移除 \(name ?? "") · \(n) 项", comment: "标签闪现：多选去掉（TX-G26）")
        case (.clear, let n?): text = String(localized: "已清除标签 · \(n) 项", comment: "标签闪现：多选 ⌃0（TX-G27）")
        }
        var pressed: TagColor?
        if case .color(let c)? = key { pressed = c }
        serial += 1
        ratingFlash = nil
        tagFlash = TagFlash(present: present, pressed: pressed, text: text, serial: serial)
        flashTask?.cancel()
        if ShotHooks.holdFlash { return }
        flashTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { tagFlash = nil }
        }
    }

    // MARK: - 撤销

    /// 撤销一次标签操作（TG5、UD-04、UD-08）：先重读文件，只撤回这次改的，不覆盖别人后来加的
    func undoTags(_ undo: TagUndo) async {
        let work: [(URL, TagEdit)] = undo.results.map { r in
            if let added = r.added, let key = FinderTagWriter.key(ofEntry: added) { return (r.url, .remove(key)) }
            return (r.url, .reinsert(r.removed))
        }
        tagWriteBusy = true
        let outcome = await Task.detached(priority: .userInitiated) { () -> [(URL, Result<TagWriteResult, TagWriteError>)] in
            work.map { url, edit in
                do { return (url, .success(try FinderTagWriter.apply(edit, to: url))) }
                catch let e as TagWriteError { return (url, .failure(e)) }
                catch { return (url, .failure(.refused(EIO))) }
            }
        }.value
        tagWriteBusy = false
        var updated = tags
        var failure: TagWriteError?
        for (url, result) in outcome {
            switch result {
            case .success(let r): updated[url] = r.tags
            case .failure(let e): failure = failure ?? e
            }
        }
        tags = updated
        tagsDidChange()
        // 单张：切到那个文件；多选：图标视图里选中这些文件（UD-05）
        let urls = undo.results.map(\.url)
        if urls.count == 1, let i = items.firstIndex(where: { $0.url == urls[0] }) {
            if isGrid { setGridSelection(GridSelection.click(urls[0]), scrollToFocus: true) } else if currentIndex != i { select(i) }
        } else if isGrid, urls.count > 1 {
            var state = GridSelectionState()
            state.selection = Set(urls)
            state.focus = urls.first
            state.anchor = urls.first
            state.lastClicked = urls.first
            setGridSelection(state, scrollToFocus: true)
        }
        if let failure {
            let reason: String = switch failure {
            // 跟在「无法撤销：」后面，英文要小写（和设壁纸的原因共用一句）
            case .vanished: WallpaperError.vanished.reason
            case .refused, .unsupportedVolume: String(localized: "这个位置不能保存标签", comment: "TX-G13")
            case .mismatch: String(localized: "保存后读回的标签不一致", comment: "TX-G22")
            case .unreadable: String(localized: "这个文件上已有的标签看不懂", comment: "标签属性格式不认识时的原因（新拟）")
            }
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法撤销：\(reason)", comment: "%@ 是原因"),
                      tone: .warning, solid: true, duration: 4)
        }
    }
}
