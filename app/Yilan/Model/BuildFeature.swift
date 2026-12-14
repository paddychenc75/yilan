import Foundation

/// 这一版“尽量做”的几项的编译期开关（v0.8 技术方案第零部分 1.1、十条决定第 10 条），三部分共用。
/// 负责人已要求全部都做，这里只是开发期开关：哪部分做完哪一项，就把那一行改成 true。
/// 没做（false）时：菜单项、按键表（`ShortcutDefaults`、查找表）、速查表、设置里整行不出现；
/// 存储里如果有它的改键记录原样留着（KC-132）。
enum BuildFeature: CaseIterable, Sendable {
    /// KC10：评星时按住 ⇧ 跳到下一张（第一部分 K6）
    case shiftRateAdvance
    /// FT17：后退 / 前进（第二部分）
    case backForward
    /// SP1：拷贝文件名（第三部分）
    case copyFileNames
    /// FT11：推出（第二部分）
    case eject
    /// FT19 / FT20：拖到边栏（第二部分）
    case dragToSidebar
    /// FT22：边栏自己跟着变（第二部分）
    case watchFolders
    /// FT24：收藏里的网络位置重新连接（第二部分）
    case reconnect

    /// 编译期常量：改这里的一行就打开或关上一项
    var isBuilt: Bool {
        switch self {
        case .shiftRateAdvance: false
        case .backForward: false
        case .copyFileNames: false
        case .eject: false
        case .dragToSidebar: false
        case .watchFolders: false
        case .reconnect: false
        }
    }
}
