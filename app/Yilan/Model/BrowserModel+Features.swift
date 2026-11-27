import SwiftUI

/// 简洁模式（v0.5 spec 第 8 节、v0.6 PRD 4.7）：一个开关，打开后只保留和看图有关的功能。
/// 收起哪些功能只在 `AppFeature` 里定义；界面、按键、菜单、筛选、撤销都问 `has(_:)`，不直接读设置。
/// 只有两种状态（完整功能 / 简洁模式），不存在别的组合
extension BrowserModel {
    /// 现在的功能闸门
    var features: FeatureGate { FeatureGate(simpleMode: settings.simpleMode) }

    /// 这个功能现在能不能用（简洁模式里收起的返回 false）
    func has(_ feature: AppFeature) -> Bool { features.allows(feature) }

    /// 打开或关闭简洁模式。正在编辑时不能打开：不然没保存的改动会丢（spec T2-15）
    func setSimpleMode(_ on: Bool) {
        guard on != settings.simpleMode, !on || edit == nil else { return }
        settings.simpleMode = on
    }

    /// 接上设置里开关变化的通知（模型创建时调用一次）
    func observeFeatureGate() {
        settings.simpleModeChanged = { [weak self] on in self?.simpleModeChanged(on: on) }
    }

    /// 开关拨动后的收尾。只清一览自己的状态，不碰用户文件（spec T3-01）
    func simpleModeChanged(on: Bool) {
        // spec T2-07、T2-14：打开简洁模式时，收起的功能留下的撤销记录作废；删除、移动到文件夹的记录保留
        if on { undoHistory.removeAll { $0.feature?.discardsUndoOnSimpleMode ?? false } }
        for feature in AppFeature.allCases { featureTurned(feature, available: has(feature)) }
    }

    /// 一个功能因为简洁模式开关而出现（available = true）或消失之后的收尾。
    /// 不写 default：新功能必须写自己的收尾，哪怕是空的
    private func featureTurned(_ feature: AppFeature, available: Bool) {
        switch feature {
        case .rating:
            if available {
                // 重新打开：星级可能在关闭期间被别的软件改过，全部重读
                resetRatings()
                if hasOpenedFolder { loadRatings() }
            } else {
                ratingLoadTask?.cancel()
                flashTask?.cancel()
                ratingFlash = nil
                if case .sidecarCreated = hint { dismissHint() }
                hintQueue.removeAll { if case .sidecarCreated = $0 { true } else { false } }
                // spec T2-04：正在生效的星级条件清掉，格式条件保留
                if browseFilter.rating.isActive {
                    var f = browseFilter
                    f.rating = RatingCriterion()
                    setBrowseFilter(f)
                }
            }
        case .edit:
            guard !available else { return }
            // spec T2-14：带「撤销」的编辑提示条立即消失
            if toast?.action == .undoEdit { hideToast() }
            rotationMenuOpen = false
        case .transfer:
            // v0.5 没有要清的状态；移动的撤销记录保留
            break
        case .finderTags:
            if available {
                // 关闭期间可能在访达里改过：全部重读（spec TG11-02）
                resetTags()
                if hasOpenedFolder { loadTags() }
            } else {
                // 不读、不显示；正在生效的标签条件清掉（PRD 4.7、spec SM-10）
                resetTags()
                if browseFilter.tags.isActive {
                    var f = browseFilter
                    f.tags = TagCriterion()
                    setBrowseFilter(f)
                }
            }
        case .finderTagEditing:
            guard !available else { return }
            // 「标签…」面板关闭、闪现清掉、带「⌘Z 撤销」的标签提示条立即消失（SM-18、SM-19）；撤销记录在上面统一作废
            closeTagsPanel()
            tagFlash = nil
            if toast?.symbol == "tag" { hideToast() }
        case .protectionToggle:
            // 保护 / 取消保护还没有做，没有状态要清；做的时候在这里补上收尾
            break
        case .filter, .wallpaper, .share, .openWith, .protectionBadge, .protectedDeleteGuard, .cameraPreviewHint:
            // 简洁模式里保留的功能，不用收尾
            break
        }
    }
}
