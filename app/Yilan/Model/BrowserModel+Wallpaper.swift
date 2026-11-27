import AppKit

/// 设为桌面壁纸（v0.6 spec WP1–WP7）
extension BrowserModel {
    /// 能不能设（spec WP1-02、WP1-03、MB-05、MB-09）：作用对象恰好是一张图片；不是多选、视频、出错卡片；
    /// 不在编辑、不在设这一张；没有确认框、批量操作
    var canSetWallpaper: Bool {
        guard has(.wallpaper), let item = current, item.kind == .image, !isMultiSelection else { return false }
        guard isGrid || failure == nil else { return false }
        return edit == nil && settingWallpaperURL == nil && pendingDelete == nil && !batchRunning && !batchModalOpen
    }

    /// 窗口所在的显示器（窗口跨两台时系统给的是占面积大的那台，全屏时是全屏所在的那台，spec WP3-01）
    var wallpaperScreen: NSScreen? { window?.screen ?? NSScreen.main }

    /// 右键菜单、「文件」菜单的「设为桌面壁纸」（spec WP2）
    func setCurrentAsWallpaper() {
        guard canSetWallpaper, let item = current, let screen = wallpaperScreen else { return }
        // 按 R 转过、没保存的显示方向（WP6）：只在画廊视图里看着的这一张上有
        let turns = isGrid ? 0 : rotation
        let preview = (showingCameraPreview && displayedItem == item) || cameraPreviewSeen.contains(item.url)
        let scale = screen.backingScaleFactor
        let pixels = CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
        let maxLong = Int(max(pixels.width, pixels.height) * 2)
        let multipleScreens = NSScreen.screens.count > 1
        let service = wallpaper
        let store = service.store
        settingWallpaperURL = item.url
        Task {
            // 超过 0.5 秒还没好：先出「正在设为桌面壁纸…」，一直显示到结束（spec WP2-02）
            let progress = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                showToast(symbol: Toast.progressSymbol, text: String(localized: "正在设为桌面壁纸…"), bottom: true, duration: 3600)
            }
            let saved = await Task.detached(priority: .userInitiated) { () -> Result<URL, WallpaperError> in
                do {
                    let image = try WallpaperRenderer.render(item, quarterTurns: turns, maxLongSide: maxLong,
                                                             screenPixels: pixels, cameraPreview: preview)
                    return .success(try store.save(image))
                } catch {
                    return .failure(WallpaperError.from(error))
                }
            }.value
            progress.cancel()
            settingWallpaperURL = nil
            switch saved {
            case .failure(let error):
                wallpaperFailed(error, item: item)
            case .success(let url):
                do {
                    try service.desktop.setImage(url, for: screen)
                } catch {
                    // 系统没采用：删掉这次的新副本，之前的副本和桌面都不动（spec WP2-04）
                    store.remove(url)
                    wallpaperFailed(.from(error), item: item)
                    return
                }
                // 只留最近 8 份（PRD 第 6 节「开发前实验后的调整」①）
                store.prune()
                let text = multipleScreens ? String(localized: "已设为这台显示器的桌面壁纸") : String(localized: "已设为桌面壁纸")
                showToast(symbol: "display", text: text, bottom: true, duration: 2)
            }
        }
    }

    private func wallpaperFailed(_ error: WallpaperError, item: MediaItem) {
        Log.app.error("设为桌面壁纸失败 \(item.name, privacy: .public)：\(error.reason, privacy: .public)")
        showToast(symbol: "exclamationmark.triangle",
                  text: String(localized: "无法设为桌面壁纸：\(error.reason)", comment: "设为桌面壁纸失败；%@ 是原因"),
                  tone: .warning, solid: true, duration: 4)
    }
}
