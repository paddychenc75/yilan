import Foundation

/// 一段幻灯片会话（技术方案第三部分 3.4.1）：不碰界面、不碰时钟的纯状态机。
/// 阶段 0（B0）只是空壳：`BrowserModel.slideshow` 恒为 nil，A 的 `stageMode` 等读 `slideshow != nil` 的代码先能编译。
/// 名字和签名之后不变；状态（showing、phase、计时、各种暂停）在 B9 加
struct SlideshowSession: Equatable {}
