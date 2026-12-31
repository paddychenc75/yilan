import Foundation

/// RAW「导出为 JPEG」（spec C6）：RAW 只看不改，可以另外导出一张 JPEG
extension BrowserModel {
    /// 右键菜单、「⋯」菜单里出不出现这一项：当前是 RAW、不是多选；（spec C6-03）
    var showsExportItem: Bool { !isMultiSelection && current?.format == .raw }

    /// 现在能不能导出（spec C6-03）：当前是 RAW，不是出错卡片、不是多选、不在导出
    var canExportCurrent: Bool {
        guard showsExportItem, exportingURL == nil, pendingDelete == nil, !batchRunning, !batchModalOpen else { return false }
        // 图标视图里没有出错卡片（failure 是画廊视图里大图的状态）
        return isGrid || failure == nil
    }

    /// 这张 RAW 已经知道处在相机预览图状态（spec C1-17：只记在内存里）
    private func knownCameraPreview(_ item: MediaItem) -> Bool {
        (showingCameraPreview && displayedItem == item) || cameraPreviewSeen.contains(item.url)
    }

    /// ⇧⌘E、菜单「导出为 JPEG」（spec C6-03 ~ C6-11）
    func exportCurrentAsJPEG() {
        guard canExportCurrent, let item = current else { return }
        let preview = knownCameraPreview(item)
        // 星级带到导出的 JPEG：用内存里已知的值
        let rating = ratings[item.url] ?? 0
        let storage = settings.ratingStorage
        let media = allFiles
        let sidecarList = Array(sidecars.entries.values)
        exportingURL = item.url
        localChangeSerial += 1
        // 一直显示到结束（spec C6-08）：结束时换成成功或失败的提示
        showToast(symbol: "square.and.arrow.up", text: String(localized: "正在导出为 JPEG…"), bottom: true, duration: 3600)
        Task {
            defer {
                exportingURL = nil
                localChangeSerial += 1
            }
            let result = await Task.detached(priority: .userInitiated) { () -> Result<ExportOutcome, ExportError> in
                do {
                    let written = try RawExport.export(item, cameraPreview: preview)
                    // 星级带到导出的 JPEG（按设置里的保存位置，spec C6-07）；写不成不算导出失败
                    var write: RatingFileIO.WriteResult?
                    let fresh = FolderScanner.item(at: written.url)
                    if rating > 0, let fresh {
                        let index = SidecarIndex(folder: written.url.deletingLastPathComponent(), sidecars: sidecarList, media: media + [fresh])
                        do { write = try RatingFileIO.write(rating, for: fresh, mode: storage, sidecars: index) }
                        catch { Log.app.error("导出的 JPEG 写星级失败：\(error.localizedDescription, privacy: .public)") }
                    }
                    return .success(ExportOutcome(written: written, item: fresh, rating: write, sourceRating: rating))
                } catch {
                    return .failure(ExportError.from(error, folder: item.url.deletingLastPathComponent()))
                }
            }.value
            switch result {
            case .success(let outcome): exportFinished(outcome, from: item)
            case .failure(let error):
                Log.app.error("导出 JPEG 失败 \(item.name, privacy: .public)：\(error.message, privacy: .public)")
                showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法导出：\(error.message)", comment: "导出为 JPEG 失败；%@ 是原因"),
                          tone: .warning, solid: true, duration: 4)
            }
        }
    }

    /// 导出成功（spec C6-09、C6-10）：还停在这张 RAW 上就跳到新文件，提示可撤销
    private func exportFinished(_ outcome: ExportOutcome, from raw: MediaItem) {
        let url = outcome.written.url
        let name = url.lastPathComponent
        let text = outcome.written.cameraPreview
            ? String(localized: "已把相机预览图导出为“\(name)”", comment: "导出相机预览图成功；%@ 是新文件名")
            : String(localized: "已导出为“\(name)”", comment: "RAW 导出为 JPEG 成功；%@ 是新文件名")
        // 导出期间换了文件夹：新文件不在眼前，撤销记录也已经换了一批，只提示
        guard let fresh = outcome.item, isInCurrentFolder(url) else {
            showToast(symbol: "checkmark.circle", text: text, bottom: true, duration: 6)
            return
        }
        noteRatingWrite(outcome.rating, url: url, rating: outcome.sourceRating)
        undoHistory.push(.export(ExportUndo(original: raw, created: url, sidecar: outcome.rating?.createdSidecar)))
        // 用户已经翻到别的文件、或者当前筛选条件把 JPEG 挡在外面：不跳，只提示
        let jump = current?.url == raw.url && filter.includes(fresh) && matchesBrowseFilter(fresh)
        noteCreatedFile(fresh, reveal: jump)
        // 图标视图里选中集合说了算：改成只选中新文件，并滚到看得见
        if jump, isGrid { setGridSelection(GridSelection.click(fresh.url), scrollToFocus: true) }
        markFresh([url])
        showToast(symbol: "checkmark.circle", text: text, action: .undoExport, bottom: true, duration: 6)
    }

    /// 新文件的星级写好了：更新界面和小文件索引（spec C6-07）
    func noteRatingWrite(_ write: RatingFileIO.WriteResult?, url: URL, rating: Int) {
        guard let write else { return }
        ownWrites.record(write.stamps())
        for touched in write.touched where touched.pathExtension.lowercased() == "xmp" { sidecars.noteWritten(touched) }
        ratingOrder.wrote(url)
        ratings[url] = rating
        persistedRatings[url] = rating
        var info = RatingInfo.unrated
        info.value = rating
        if case .sidecar(let side) = write.location { info.sidecarURL = side; info.sidecar = rating } else { info.embedded = rating }
        ratingInfo[url] = info
        ratingsDidChange()
    }

    func isInCurrentFolder(_ url: URL) -> Bool {
        guard let folder = folderURL else { return false }
        return url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
    }

    // MARK: - 撤销（spec C6-10）

    /// 撤销导出：导出的 JPEG（和为它新建的 .xmp）进废纸篓，回到原来的 RAW。
    /// 幻灯片进行中：当前放的这一张不变（SL-77）
    func undoExport(_ entry: ExportUndo) async {
        guard !trashBusy else { return }
        trashBusy = true
        localChangeSerial += 1
        defer {
            trashBusy = false
            localChangeSerial += 1
        }
        undoHistory.pop()
        hideToast()
        let created = entry.created, sidecar = entry.sidecar
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
            Result {
                _ = try TrashService.trash(created)
                if let sidecar, FileManager.default.fileExists(atPath: sidecar.path) { _ = try? TrashService.trash(sidecar) }
            }
        }.value
        if case .failure(let error) = result {
            let reason = (error as? ExportError)?.message ?? error.localizedDescription
            Log.app.error("撤销导出失败：\(reason, privacy: .public)")
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法撤销：\(reason)", comment: "%@ 是原因"),
                      tone: .warning, solid: true, duration: 4)
            return
        }
        if let sidecar { sidecars.noteRemoved(sidecar) }
        forgetCaches(for: [created])
        let all = allFiles.filter { $0.url != created }
        let normal = all.first { $0.url == entry.original.url } ?? current
        // 幻灯片正放着的就是那个文件：它没了，照平时显示原来的 RAW
        replaceFiles(all, showing: slideshowUndoTarget?.url == created ? normal : undoShowing(normal))
    }
}

/// 一次导出的结果（后台算好交回主线程）
struct ExportOutcome: Sendable {
    let written: RawExport.Written
    let item: MediaItem?
    let rating: RatingFileIO.WriteResult?
    /// RAW 的星级（带到新文件上的那个值）
    let sourceRating: Int
}
