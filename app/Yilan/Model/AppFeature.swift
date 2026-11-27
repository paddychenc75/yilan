import Foundation

/// 一览里每一个「会因简洁模式而出现或消失」的功能（v0.6 PRD 4.7、v0.5 PRD 4.3）。
/// 「简洁模式收起什么」只在这个文件里定义：界面、菜单、按键、筛选、撤销、提示都通过 `FeatureGate` 问这里，
/// 不直接读简洁模式的开关。新功能必须加在这里，并在下面两个 `switch` 里登记（不写 default，漏了编译不过）
enum AppFeature: CaseIterable, Sendable {
    // v0.5 已有
    /// 评星：数字键、星标、信息行的星、筛选的星级部分、「文件 › 评星」、设置和快捷键页里评星的部分
    case rating
    /// 编辑：编辑按钮、E、「编辑」菜单项、保存旋转、拉直、RAW 的「导出为 JPEG」
    case edit
    /// 复制到 / 移动到文件夹
    case transfer
    /// 筛选面板（按格式筛选属于「看」，简洁模式里保留；星级部分归 `rating`）
    case filter

    // v0.6（先登记归类，入口在后面的阶段接上）
    /// 设为桌面壁纸（WP）
    case wallpaper
    /// 共享…（SH1）
    case share
    /// 打开方式（OW1）
    case openWith
    /// 访达标签（只读的部分）：读标签、缩略图和信息行的色点、信息面板的「标签」、「拷贝信息」的标签行、筛选的标签分区（TG1、TG4、TG11）
    case finderTags
    /// 访达标签（写的部分）：右键色点一排、「标签…」、菜单栏标签菜单、⌃0–⌃7、标签的撤销、快捷键页的标签一组（TG2、TG3、TG5、TG8、TG9）。
    /// 写法还在等负责人决定，这一部分还没做（isBuilt 为 false）
    case finderTagEditing
    /// 受保护标记：小锁、信息面板的「已保护」、筛选的「已保护」（LK）
    case protectionBadge
    /// 保护 / 取消保护（LK5）
    case protectionToggle
    /// 删除确认框里对受保护照片的提醒和勾选（防误删，任何模式都有）
    case protectedDeleteGuard
    /// 相机预览图提示：黄色「预览」角标、可点的黄色标注和气泡（PV）。气泡里的「导出为 JPEG」按钮归 `edit`
    case cameraPreviewHint
}

/// 简洁模式里这个功能是保留还是收起
enum SimpleModeRule: Sendable {
    case kept, hidden
}

extension AppFeature {
    /// 简洁模式里保留还是收起。原则：「看」和「把图拿去用」保留，「整理」和「改文件」收起（PRD 4.7）
    var inSimpleMode: SimpleModeRule {
        switch self {
        case .rating, .edit, .transfer, .finderTags, .finderTagEditing, .protectionToggle:
            .hidden
        case .filter, .wallpaper, .share, .openWith, .protectionBadge, .protectedDeleteGuard, .cameraPreviewHint:
            .kept
        }
    }

    /// 打开简洁模式时，这个功能留下的撤销记录作不作废（v0.5 spec T2-07、T2-14；v0.6 spec SM-18）
    var discardsUndoOnSimpleMode: Bool {
        switch self {
        case .rating, .edit, .finderTags, .finderTagEditing, .protectionToggle:
            true
        // v0.5 的行为：移动到文件夹的撤销保留
        case .transfer:
            false
        case .filter, .wallpaper, .share, .openWith, .protectionBadge, .protectedDeleteGuard, .cameraPreviewHint:
            false
        }
    }
}

extension AppFeature {
    /// 这一版已经做出来了没有。没做出来的功能在菜单描述里留了位置，但整项不出现（spec 各组「这一版没做时」、CM-16）。
    /// 做完一个功能就把它改成 true，同时把它的入口补进 SimpleModeTableTests 的入口表
    var isBuilt: Bool {
        switch self {
        case .rating, .edit, .transfer, .filter, .wallpaper, .cameraPreviewHint, .finderTags, .share, .openWith, .finderTagEditing:
            true
        case .protectionBadge, .protectionToggle, .protectedDeleteGuard:
            false
        }
    }
}

/// 功能闸门：某个功能现在能不能用。只由简洁模式这一个开关决定
struct FeatureGate: Equatable, Sendable {
    let simpleMode: Bool

    /// 完整功能（简洁模式关着）
    static let full = FeatureGate(simpleMode: false)

    func allows(_ feature: AppFeature) -> Bool {
        !simpleMode || feature.inSimpleMode == .kept
    }
}
