import AppKit

// v0.8 新建文件夹、用所选项新建文件夹（技术方案第二部分做法 A13；规格 NF-01 至 NF-55；设计稿画板 525、526）。
// 碰盘的两步（打开时看“建在哪”、点“建立”时 mkdir）都在那个卷的读盘队上做，主线程不碰盘（NF-20）

/// 开着的新建文件夹对话框（做法 A13）
struct FolderDialog: Equatable {
    enum Kind: Equatable {
        /// 新建文件夹（NF-01 至 NF-27）
        case plain
        /// 用所选项新建文件夹（NF-28 至 NF-47）：打开前算好的计划、选中的总项数（受保护那一行的 X）、要移进去的对象
        case withSelection(plan: OpPlan, selectedCount: Int, targets: [MediaItem])
    }

    let kind: Kind
    /// 建在哪
    let parent: URL
    /// 第几次打开（后台探测回来时认它）
    let serial: Int
    /// “建在…”一行里的位置（NF-07）：本机磁盘上是文件夹名，外接盘、存储卡、网络盘上是“盘名 › 文件夹名”，盘的根上只写盘名
    var placeName: String
    /// 只读时说明里写的盘名（NF-T13）
    var volumeName: String
    /// 框里的名字（没去首尾空格）。默认“未命名文件夹”或“未命名文件夹 2”（NF-08、NF-09）
    var name: String
    /// 用户改过名字：后台探测回来时不再换默认名字
    var nameEdited = false
    /// 后台探测的结果；nil = 还没判断完，“建立”不能点（NF-20）
    var probe: LocationProbe?
    /// 正在建：按钮、回车、Esc 都不再起作用
    var creating = false
    /// 每变一次把光标放进名字框、全选（打开时、默认名字换成“未命名文件夹 2”时）
    var focusToken = 1
    var skippedFolderNote: String? = nil

    /// 名字的问题（边打边算，NF-10 至 NF-17、NF-48、NF-49）。探测回来之前只按名字本身检查
    var nameProblem: FolderName.Problem? {
        FolderName.problem(name, existing: probe?.childFolders ?? [], existingFiles: probe?.childFiles ?? [],
                           caseSensitive: probe?.caseSensitive ?? false)
    }

    /// 位置的问题（NF-18、NF-19）：打开对话框就知道的只读、没有权限
    enum LocationProblem: Equatable { case readOnly, denied }

    var locationProblem: LocationProblem? {
        guard let probe, probe.exists, probe.isDirectory else { return nil }
        if probe.volumeReadOnly { return .readOnly }
        // 读这一层时被拒绝、或者没有写权限：都是“没有权限”。连不上、找不到不在这里说，点“建立”时按系统给的原因说（NF-26）
        if !probe.writable, probe.problem == nil || probe.problem == .denied { return .denied }
        return nil
    }

    /// 名字框下面的红字（NF-10）；位置的问题优先。空名字不说明（NF-14）
    var message: String? {
        switch locationProblem {
        case .readOnly?:
            return String(localized: "“\(volumeName)”是只读的，不能在这里新建文件夹。", comment: "新建文件夹对话框说明：位置只读（NF-T13）；%@ 是盘名")
        case .denied?:
            return String(localized: "没有权限在“\(FolderDisplayName.name(of: parent))”里新建文件夹。",
                          comment: "新建文件夹对话框说明：打开时就知道没有权限（NF-T14）；%@ 是文件夹名")
        case nil:
            return nameProblem.flatMap { Self.text(for: $0, name: FolderName.trimmed(name)) }
        }
    }

    /// 名字的问题对应的说明（NF-T08 至 NF-T12）；空的不说明
    static func text(for problem: FolderName.Problem, name: String) -> String? {
        switch problem {
        case .empty: nil
        case .invalidCharacter: String(localized: "名字里不能有“/”或“:”。", comment: "新建文件夹对话框说明：名字里有“/”或“:”（NF-T10）")
        case .leadingDot: String(localized: "以“.”开头的文件夹会被隐藏，换一个名字。")
        case .tooLong: String(localized: "名字太长了。")
        case .duplicateFolder: String(localized: "这里已经有一个叫“\(name)”的文件夹了。", comment: "新建文件夹对话框说明：和文件夹重名（NF-T08）；%@ 是名字")
        case .duplicateFile: String(localized: "这里已经有一个叫“\(name)”的文件了。", comment: "新建文件夹对话框说明：和文件重名（NF-T09）；%@ 是名字")
        }
    }

    /// 名字框画成红框（NF-10）：名字有问题、又不是空的
    var nameInvalid: Bool {
        guard let problem = nameProblem else { return false }
        return problem != .empty
    }

    /// “建立”“建立并移入”能不能点（NF-10、NF-14、NF-18 至 NF-20）
    var canCreate: Bool { probe != nil && !creating && nameProblem == nil && locationProblem == nil }

    /// 标题（NF-T03、NF-T20）
    var title: String {
        switch kind {
        case .plain: String(localized: "新建文件夹", comment: "新建文件夹对话框标题（NF-T03）")
        case .withSelection(let plan, _, _):
            String(localized: "用所选的 \(plan.units.count) 项新建文件夹", comment: "用所选项新建文件夹对话框标题（NF-T20）；%lld 是会移动的项数")
        }
    }

    /// 用所选项新建：标题下面的一行（NF-33：文件数比项数多时才写括号，NF-T21、NF-T22）
    var detail: String? {
        guard case .withSelection(let plan, _, _) = kind else { return nil }
        let units = plan.units.count, files = plan.mediaFileCount
        let line = files > units
            ? String(localized: "\(units) 项（\(files) 个文件）会移到新文件夹里。", comment: "用所选项新建文件夹对话框说明（NF-T21）；项数、文件数")
            : String(localized: "\(units) 项会移到新文件夹里。", comment: "用所选项新建文件夹对话框说明（NF-T22）；项数")
        return [line, skippedFolderNote].compactMap { $0 }.joined(separator: "\n")
    }

    /// 用所选项新建、对象里有受保护的：说明下面带小锁的一行（NF-34、NF-T24，0.7 已有的那一句）
    var protectedNote: String? {
        guard case .withSelection(let plan, let selected, _) = kind, !plan.protected.isEmpty else { return nil }
        return String(localized: "选中了 \(selected) 项，其中 \(plan.protected.count) 项受保护，不会移动。",
                      comment: "常用文件夹确认框里受保护的说明（TF-T19）；选中的项数、受保护的项数")
    }

    /// 叠放的前三张（按列表顺序，NF-32）和右上角的数量
    var preview: [MediaItem] {
        guard case .withSelection(let plan, _, _) = kind else { return [] }
        return plan.units.prefix(3).map(\.shown)
    }

    var previewCount: Int {
        guard case .withSelection(let plan, _, _) = kind else { return 0 }
        return plan.units.count
    }

    /// “建在…”一行（NF-07、NF-T05）
    var placeLine: String { String(localized: "建在“\(placeName)”里", comment: "新建文件夹对话框“建在…”一行（NF-T05）；%@ 是文件夹名或“盘名 › 文件夹名”") }

    /// 蓝色按钮（NF-T07、NF-T23）
    var confirmTitle: String {
        switch kind {
        case .plain: String(localized: "建立", comment: "新建文件夹对话框按钮（NF-T07）")
        case .withSelection: String(localized: "建立并移入", comment: "用所选项新建文件夹对话框按钮（NF-T23）")
        }
    }

    var isWithSelection: Bool {
        if case .withSelection = kind { return true }
        return false
    }
}

/// 建文件夹被系统拒绝时的提示框（NF-26、画板 525 ⑥）
struct FolderCreateFailure: Equatable {
    /// NF-T16
    let title: String
    /// NF-T17 或 NF-T18
    let message: String
}

extension BrowserModel {
    /// 真的建文件夹：只经 FolderIO.createFolder（常用文件夹的源码扫描只允许这里和 performTransfer 调它，FV-63）
    nonisolated static let liveFolderCreator: @Sendable (String, URL) -> Result<CreatedFolder, FolderIOError> = {
        FolderIO.createFolder(named: $0, in: $1)
    }

    // MARK: - 什么时候能用（NF-05、NF-30、NF-31）

    /// 整理对话框或它的失败提示框开着（第一部分分发“对话框开着时按键给输入框”那一层用；`batchModalOpen` 也算它）
    var folderDialogOpen: Bool { folderDialog != nil || folderCreateFailure != nil }

    /// “新建文件夹…”能不能用（NF-05）：打开了文件夹；没有批量操作、确认框、对话框、幻灯片；主窗口在最前。铺满、全屏能用
    var canNewFolder: Bool { folderURL != nil && canOpenFolderDialog }

    /// 不看有没有打开文件夹的那部分：边栏右键菜单传了文件夹，欢迎页也能用（NF-03）
    var canOpenFolderDialog: Bool { canSwitchFolder && slideshow == nil && UpdateChecker.shared.sheetRelease == nil }

    /// “用所选项新建文件夹…”能不能用（NF-30）：再加上有作用对象、不全是受保护的
    var canNewFolderWithSelection: Bool { canNewFolder && canMove }

    /// 作用对象全是受保护的（NF-31）：菜单项灰、悬停写原因；按键出同一句的警告条
    var newFolderWithSelectionAllProtected: Bool {
        canNewFolder && canTransfer && !canMove
    }

    // MARK: - 打开对话框

    /// 新建文件夹（NF-02、NF-03）：“文件 › 新建文件夹…”、⇧⌘N 建在当前文件夹里；
    /// 边栏右键菜单的“新建文件夹…”传右键的那个文件夹（这是给边栏右键菜单接的入口）。灰的时候没有反应
    func requestNewFolder(in folder: URL? = nil) {
        guard canOpenFolderDialog, let parent = folder ?? folderURL else { return }
        openFolderDialog(.plain, parent: parent)
    }

    /// 用所选项新建文件夹（NF-28、NF-29）：对象是 transferTargets（图标视图选中的全部、大图是当前这一张）。
    /// 打开之前先按移动算计划（有没验明的一对先当场验），对话框里的数字、叠放的缩略图都从这份计划来（NF-32 至 NF-34）。
    /// 全是受保护的：出深色警告条（NF-31），什么都不开
    func requestNewFolderWithSelection() {
        if newFolderWithSelectionAllProtected {
            showToast(symbol: "lock", text: moveProtectedHint, tone: .warning, solid: true, duration: 4)
            return
        }
        guard canNewFolderWithSelection, let parent = folderURL else { return }
        let targets = transferTargets
        let folderNote = skippedFolderNote
        if let plan = planUnitsIfReady(for: targets, action: .move) {
            openWithSelection(plan, targets: targets, parent: parent, folderNote: folderNote)
            return
        }
        trashBusy = true
        Task {
            let plan = await planUnits(for: targets, action: .move)
            trashBusy = false
            guard !plan.cancelled, canNewFolder else { return }
            openWithSelection(plan, targets: targets, parent: parent, folderNote: folderNote)
        }
    }

    private func openWithSelection(_ plan: OpPlan, targets: [MediaItem], parent: URL, folderNote: String?) {
        guard !plan.units.isEmpty else {
            // 当场验完全都受保护（PR-211 的写法同 performTransfer）
            if !plan.protected.isEmpty {
                let text = plan.protected.count == 1 ? protectedNotMovedText(plan.protected[0]) : Self.protectedMoveHint
                showToast(symbol: "lock", text: text, tone: .warning, solid: true, duration: 4)
            }
            return
        }
        openFolderDialog(.withSelection(plan: plan, selectedCount: targets.count, targets: targets), parent: parent, folderNote: folderNote)
    }

    /// 打开对话框，同时在后台看“建在哪”（NF-20）。不再问能不能用（调用方问过；截图钩子直接调）
    func openFolderDialog(_ kind: FolderDialog.Kind, parent: URL, folderNote: String? = nil) {
        closeCheatSheet()
        folderDialogSerial += 1
        let serial = folderDialogSerial
        let volumes = sidebar.volumes
        folderDialog = FolderDialog(kind: kind, parent: parent, serial: serial,
                                    placeName: Self.placeName(parent: parent, volumes: volumes),
                                    volumeName: Self.volume(of: parent, in: volumes)?.name ?? FolderDisplayName.name(of: parent),
                                    name: FolderName.baseName, skippedFolderNote: folderNote)
        let probe = folderProbe
        Task {
            let result = await DiskQueues.shared.run(for: parent) { probe(parent) }
            folderProbeArrived(result, serial: serial)
        }
    }

    /// 后台探测回来（NF-09、NF-18 至 NF-20）：没改过名字时按这里已有的名字换成“未命名文件夹 2”…；盘名用探到的
    func folderProbeArrived(_ probe: LocationProbe, serial: Int) {
        guard var d = folderDialog, d.serial == serial else { return }
        d.probe = probe
        // 不在“位置”组的卷上（启动盘、边栏还没列出卷）：盘名用探到的
        if Self.volume(of: d.parent, in: sidebar.volumes) == nil, let name = probe.volumeName { d.volumeName = name }
        if !d.nameEdited {
            let fresh = FolderName.defaultName(existing: probe.childNames, caseSensitive: probe.caseSensitive)
            if fresh != d.name {
                d.name = fresh
                d.focusToken += 1
            }
        }
        folderDialog = d
    }

    /// 名字框改了（拼音选字期间不算，FolderNameField 已经挡掉）
    func setFolderDialogName(_ name: String) {
        guard var d = folderDialog, d.name != name, !d.creating else { return }
        d.name = name
        d.nameEdited = true
        folderDialog = d
    }

    /// 取消、Esc（NF-21）：什么都不做，关掉。正在建时不理
    func cancelFolderDialog() {
        guard let d = folderDialog, !d.creating else { return }
        folderDialog = nil
    }

    // MARK: - 建

    /// 点“建立”“建立并移入”、回车（NF-21、NF-22、NF-37）：不能点时没有反应
    func submitFolderDialog() {
        guard var d = folderDialog, d.canCreate else { return }
        d.creating = true
        folderDialog = d
        let name = FolderName.trimmed(d.name), parent = d.parent
        let create = folderCreator
        Task {
            let result = await DiskQueues.shared.run(for: parent) { create(name, parent) }
            await finishCreating(result, dialog: d, name: name)
        }
    }

    private func finishCreating(_ result: Result<CreatedFolder, FolderIOError>, dialog d: FolderDialog, name: String) async {
        guard folderDialog?.serial == d.serial else { return }
        folderDialog = nil
        switch result {
        case .success(let created):
            // 留在当前文件夹，不跳进去；边栏开着时它出现在上一级下面（NF-22、NF-24、NF-41）
            revealCreatedFolder(created)
            switch d.kind {
            case .plain:
                // 不进撤销记录（NF-27）
                showToast(symbol: "folder", text: String(localized: "已建立文件夹“\(name)”", comment: "顶部提示条：建好文件夹（NF-T15）；%@ 是名字"),
                          duration: 2)
            case .withSelection(_, _, let targets):
                // 按 0.7「移动到文件夹」的规则移进去（NF-37 至 NF-40）；一项都没进去时删掉这个空文件夹（NF-45）
                await performTransfer(.move, targets, to: created.url, origin: .newFolder,
                                      prepare: TransferPrepare(createdFolder: created))
            }
        case .failure(let error):
            // 被系统拒绝：提示框，磁盘上什么都没多；用所选项新建时一项都不动（NF-26、NF-50、NF-51）
            Log.app.error("新建文件夹失败 \(name, privacy: .public)：\(String(describing: error), privacy: .public)")
            folderCreateFailure = Self.createFailure(error, name: name, parent: d.parent)
        }
    }

    /// 提示框的文字（NF-T16 至 NF-T18）
    nonisolated static func createFailure(_ error: FolderIOError, name: String, parent: URL) -> FolderCreateFailure {
        let title = String(localized: "没能建立“\(name)”", comment: "提示框标题：建文件夹失败（NF-T16）；%@ 是名字")
        let message: String
        switch error {
        case .failed(.denied):
            message = String(localized: "没有权限在“\(FolderDisplayName.name(of: parent))”里新建文件夹。磁盘上什么都没有改。",
                             comment: "提示框正文：没有权限建文件夹（NF-T17）；%@ 是文件夹名")
        case .alreadyExists(let isDirectory):
            // 打开对话框之后别人刚建了同名的（NF-50）：用对话框里同一句说明原因
            let reason = FolderDialog.text(for: isDirectory ? .duplicateFolder : .duplicateFile, name: name) ?? ""
            message = otherReason(reason)
        case .failed(let problem):
            message = otherReason(createFailureReason(problem))
        }
        return FolderCreateFailure(title: title, message: message)
    }

    /// 「系统给的原因。磁盘上什么都没有改。」（NF-T18）：原因自己带的句号去掉，免得重复
    nonisolated static func otherReason(_ reason: String) -> String {
        var text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, "。.".contains(last) { text.removeLast() }
        return String(localized: "\(text)。磁盘上什么都没有改。", comment: "提示框正文：建文件夹失败的其他原因（NF-T18）；%@ 是系统给的原因")
    }

    /// 提示框的“好”、回车、Esc（NF-26）
    func dismissFolderCreateFailure() {
        folderCreateFailure = nil
    }

    /// 建好了：建在当前文件夹里的，图标视图里当场出现格子（GF-103a）。边栏只有一层以后不再在边栏里插行（v0.8 第六部分）
    func revealCreatedFolder(_ created: CreatedFolder) {
        insertCreatedSubfolder(created)
        // 边栏那一侧（NF-24、NF-41）；乙把边栏改成一层以后这个适配函数是空的
        sidebarFolderCreated(created.url)
    }

    // MARK: - “建在…”一行（NF-07）

    /// parent 所在的“位置”组里的卷（外接盘、存储卡、网络盘、磁盘映像、第二块内置盘）；在启动盘上是 nil
    nonisolated static func volume(of parent: URL, in volumes: [VolumeInfo]) -> VolumeInfo? {
        let path = VolumeTable.normalized(parent.standardizedFileURL.path)
        guard let mp = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)) else { return nil }
        return volumes.first { VolumeTable.normalized($0.mountPoint) == mp }
    }

    /// 本机磁盘上写文件夹名；别的盘上写“盘名 › 文件夹名”；盘的根上只写盘名（NF-07）
    nonisolated static func placeName(parent: URL, volumes: [VolumeInfo]) -> String {
        let path = VolumeTable.normalized(parent.standardizedFileURL.path)
        // 文件夹名写显示的名字（SB-221、SB-222：在“应用程序”里写“应用程序”，启动盘的根写“Macintosh HD”）
        guard let v = volume(of: parent, in: volumes) else { return FolderDisplayName.name(of: parent) }
        if VolumeTable.normalized(v.mountPoint) == path { return v.name }
        return "\(v.name) › \(FolderDisplayName.name(of: parent))"
    }

    // MARK: - 按键（NF-21）

    /// 对话框或它的提示框开着时的按键（分发最前面的一层）：回车 = 建立（能点时）、Esc = 取消，提示框上两个都是“好”；
    /// 拼音选字中的回车、Esc 给输入法。一览自己的快捷键都不触发；其余的键交给输入框
    func handleFolderDialogKey(_ event: NSEvent, match: Keymap.Match?) -> Bool {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        // 剪切、拷贝、粘贴、全选、撤销、重做：给输入框，不走菜单（菜单的 ⌘Z 会撤销文件操作）
        if let action = KeyRouter.textAction(KeyChord(event, layout: keymapStore.layout)) {
            if folderCreateFailure == nil { NSApp.sendAction(action.selector, to: nil, from: nil) }
            return true
        }
        let isReturn = event.keyCode == KeyCode.returnKey || event.keyCode == KeyCode.keypadEnter
        let isEscape = event.keyCode == KeyCode.escape
        if folderCreateFailure != nil {
            if isReturn || isEscape { dismissFolderCreateFailure() }
            return isReturn || isEscape || match != nil || event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        }
        if isReturn { submitFolderDialog(); return true }
        if isEscape { cancelFolderDialog(); return true }
        // 第一部分的快捷键（单键和带 ⌘ 的）一律不触发；文字编辑用的键已经由 KeyRouter 直接交给了输入框
        if match != nil { return true }
        return false
    }
}
