import Foundation

/// 幻灯片怎么结束的（技术方案第三部分 3.4.2）：用户退出、放完了、被别的操作带着自动退出
enum SlideshowStop {
    case user, finished, auto
}

// 幻灯片（技术方案第三部分 3.4）。阶段 0（B0）只是空壳：什么行为都没有，签名之后不变；B9 接上开始、退出、计时
extension BrowserModel {
    /// 现在能不能开始 / 退出幻灯片（菜单、⇧⌘F）。空壳阶段恒为 false
    var canToggleSlideshow: Bool { false }

    /// 退出幻灯片。空壳阶段什么都不做（`slideshow` 恒为 nil）
    func stopSlideshow(_ reason: SlideshowStop = .user) {}
}
