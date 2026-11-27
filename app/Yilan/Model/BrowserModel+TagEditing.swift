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
    var tagTargets: [MediaItem] { handOffTargets }

    /// 现在能不能改标签（TG8-03 的一部分；主窗口、文字焦点等按键条件在按键处理里另外判断）
    var canEditTags: Bool {
        has(.finderTagEditing) && !tagTargets.isEmpty && edit == nil && pendingDelete == nil
            && !batchRunning && !batchModalOpen && !tagWriteBusy
    }

    /// 某个标签在作用对象上的情况：全都有 / 一部分有 / 都没有（颜色按颜色号认）
    func tagMark(_ key: TagKey) -> TagDotState.Mark {
        let targets = tagTargets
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

    /// 新打的颜色标签用什么名字（PRD 第 6 节「标签怎么写进文件」）：
    /// ① 当前文件夹里同颜色标签出现最多的名字；② 一览以前见过的同颜色标签名；③ 系统给的默认名；④ 兜底名
    func colorTagName(_ color: TagColor) -> String {
        var counts: [String: Int] = [:]
        for list in tags.values { for tag in list where tag.color == color { counts[tag.name, default: 0] += 1 } }
        if let best = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) { return best.key }
        if let seen = settings.seenTagColorNames[color.rawValue], !seen.isEmpty { return seen }
        let labels = NSWorkspace.shared.fileLabels
        if labels.indices.contains(color.rawValue), !labels[color.rawValue].isEmpty { return labels[color.rawValue] }
        return color.fallbackName
    }

    /// 显示名：颜色标签按上面的规则，无色标签就是名字
    func tagDisplayName(_ key: TagKey) -> String {
        switch key {
        case .color(let c): colorTagName(c)
        case .name(let n): n
        }
    }

    /// 读到标签后顺手记下见过的颜色标签名（文件夹里出现最多的那个）
    func rememberSeenColorNames() {
        var map = settings.seenTagColorNames
        var changed = false
        for color in TagColor.allCases {
            var counts: [String: Int] = [:]
            for list in tags.values { for tag in list where tag.color == color { counts[tag.name, default: 0] += 1 } }
            guard let best = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key,
                  map[color.rawValue] != best else { continue }
            map[color.rawValue] = best
            changed = true
        }
        if changed { settings.seenTagColorNames = map }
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
            case .name(let n): raw = FinderTagWriter.entry(name: n, color: nil)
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
        let multi = total > 1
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
                        failures: failures, anyWritten: !written.isEmpty)
        }
    }

    private func tagFeedback(kind: TagUndo.Kind, name: String?, key: TagKey?, source: TagSource, total: Int, multi: Bool,
                             failures: [TagWriteError], anyWritten: Bool) {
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
            // 一部分写不进（TG7-03）
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "\(total) 项里有 \(failures.count) 项所在的位置不能保存标签", comment: "多选打标签有一部分写不进（TX-G19）"),
                      detail: anyWritten ? undo : nil, action: anyWritten ? .undo : nil, tone: .warning, duration: 4)
        } else {
            let text: String = switch kind {
            case .add: String(localized: "已给 \(total) 项添加标签“\(name ?? "")”", comment: "多选打标签（TX-G10）；%1$lld 是数量，%2$@ 是标签名")
            case .remove: String(localized: "已移除 \(total) 项的标签“\(name ?? "")”", comment: "多选去标签（TX-G11）；%1$lld 是数量，%2$@ 是标签名")
            case .clear: String(localized: "已清除 \(total) 项的全部标签", comment: "多选 ⌃0（TX-G12）；%lld 是数量")
            }
            showToast(symbol: "tag", text: text, detail: undo, action: .undo, duration: 4)
        }
        if source == .keyboard { flashTags(kind: kind, name: name, key: key, count: total) }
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
        guard has(.finderTagEditing), mainWindowIsKey, !filterPanelOpen, canEditTags else { return }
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
            case .vanished: String(localized: "文件已经不在原处")
            case .refused, .unsupportedVolume: String(localized: "这个位置不能保存标签", comment: "TX-G13")
            case .mismatch: String(localized: "保存后读回的标签不一致", comment: "TX-G22")
            case .unreadable: String(localized: "这个文件上已有的标签看不懂", comment: "标签属性格式不认识时的原因（新拟）")
            }
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法撤销：\(reason)", comment: "%@ 是原因"),
                      tone: .warning, solid: true, duration: 4)
        }
    }
}
