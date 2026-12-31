import AppKit
import Foundation
import Observation

/// 原生仍支持放大到 3200%。保留常用档位以上的高倍率，用于检查像素。
enum PhotoZoomStep: Int, CaseIterable, Sendable {
    case presets = 0, ten = 10, quarter = 25, half = 50

    var title: LocalizedStringResource {
        self == .presets ? "常用档位" : "\(rawValue) 个百分点"
    }

    private static let stops: [CGFloat] = [
        10, 15, 20, 25, 33, 50, 67, 75, 100, 125, 150, 175, 200, 250, 300, 400, 600, 800, 1200, 1600, 2400, 3200
    ]

    /// 经过适应位置时先停在那里。连续手势结束在两个档位中间时，沿操作方向进入下一个档。
    func target(scale: CGFloat, fit: CGFloat, increasing: Bool) -> CGFloat {
        // 110% 的二进制浮点数乘回 100 会略大于 110；清除运算噪声，固定步长往返不漂移。
        let percent = (scale * 100_000_000).rounded() / 1_000_000
        let next: CGFloat
        if self != .presets {
            next = percent + CGFloat(increasing ? rawValue : -rawValue)
        } else if increasing {
            next = Self.stops.first { $0 > percent + 0.5 } ?? 3200
        } else {
            next = Self.stops.last { $0 < percent - 0.5 } ?? 0
        }
        if (scale > fit && next <= fit * 100 + 0.5) || (scale < fit && next >= fit * 100 - 0.5) { return fit }
        return max(0, min(32, next / 100))
    }
}

/// 设置（设计稿 05 系统界面 · 设置）。全部存在 UserDefaults 里，界面和浏览逻辑共用一份
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings(defaults: AppDefaults.store)

    enum Key {
        /// 改过的快捷键（v0.8 第一部分 4.1）：JSON，只有 `KeymapStore` 读写
        static let shortcutOverrides = "shortcutOverrides"
        static let loopVideo = "loopVideo"
        static let autoplayVideo = "autoplayVideo"
        static let rememberFilter = "rememberFilter"
        static let wrapAround = "wrapAround"
        static let reopenLastFolder = "reopenLastFolder"
        static let startFilter = "startFilter"
        static let autoHideControls = "autoHideControls"
        static let hideDelay = "hideDelay"
        static let reduceMotion = "reduceMotion"
        static let ambientBackground = "ambientBackground"
        static let scrollZooms = "scrollZooms"
        static let photoZoomStep = "photoZoomStep"
        static let confirmBeforeDelete = "confirmBeforeDelete"
        static let autoAdvanceAfterRating = "autoAdvanceAfterRating"
        static let flashRatingOnStage = "flashRatingOnStage"
        static let autoCheckUpdates = "autoCheckUpdates"
        /// 2026-11-18 默认改成小文件：换了新键名，试用版里存的旧值（当时的默认是写入文件内部）不再沿用
        static let ratingStorage = "ratingStorageMode"
        static let lastLaunchedVersion = "lastLaunchedVersion"
        static let didShowSidecarHint = "didShowSidecarHint"
        /// 第一次给视频建星级小文件的说明出过没有（v0.7 VR-10，和照片的分开记）
        static let didShowVideoSidecarHint = "didShowVideoSidecarHint"
        /// 第一次显示相机预览图的说明已经出现过（spec C1-13）
        static let didShowCameraPreviewHint = "didShowCameraPreviewHint"
        /// 上次用户主动选的视图、打开文件夹时用哪种视图、图标视图的缩略图大小（spec V6、V5）
        static let lastViewMode = "lastViewMode"
        static let openFolderView = "openFolderView"
        static let gridSize = "gridSize"
        /// 「复制到 / 移动到文件夹」上次选的目标文件夹（spec R9-02）
        static let lastTransferFolder = "lastTransferFolder"
        /// 「铺满窗口」开关（v0.7 VX-21、VX-27）
        static let fillWindow = "fillWindow"
        /// 第一次打开铺满的提示已经出现过（v0.7 VX-37）
        static let didShowFillHint = "didShowFillHint"
        /// 「同名文件」一组的三个开关（v0.7 PR9、PR16）
        static let pairRawJPEG = "pairRawJPEG"
        static let pairLivePhoto = "pairLivePhoto"
        static let moveCompanions = "moveCompanions"
        /// 第一次遇到合成的一项的提示已经出现过（v0.7 PR-265）：RAW + JPEG、实况照片各一个
        static let didShowPairHintRaw = "didShowPairHintRaw"
        static let didShowPairHintLive = "didShowPairHintLive"
        /// “切换图片时保持放大”（v0.7 ZM-21、ZM-22；v0.8 去掉过，v0.8.2 恢复，沿用原来的键，以前存过的选择照旧）
        static let keepZoom = "keepZoom"
        /// 默认排序方式（v0.7 ST-29）：ItemSortOrder 的 JSON 字符串
        static let defaultSort = "defaultSort"
        /// VA5：所有目录共用一份排序覆盖和日期分组，独立于默认排序。
        static let sortOverride = "sortOverride"
        static let dateGrouping = "dateGrouping"
        static let groupDate = "groupDate"
        static let groupsNewestFirst = "groupsNewestFirst"
        /// 幻灯片每张停多久（v0.7 SL-39、SL-40）：2、3、5、10 秒
        static let slideshowInterval = "slideshowInterval"
        /// 幻灯片循环播放（v0.7 SL-98）
        static let slideshowLoop = "slideshowLoop"
        static let presentationSound = "presentationSound"
        static let presentationMusic = "presentationMusic"
        /// 放映和短片的“显示日期”（VA6-37）
        static let presentationDate = "presentationDate"
        /// 幻灯片随机顺序（v0.7 SL-120）
        static let slideshowShuffle = "slideshowShuffle"
        /// 常用文件夹（v0.7 TF1）：`[{"path": …}]` 的 JSON Data，最多 3 个
        /// 0.7 的常用文件夹：0.8 起只读不写、不删（降回 0.7 时三个文件夹还在，FV-107）
        static let favoriteFolders = "favoriteFolders"
        /// 0.8 的常用文件夹（种类、名字、方式，FV-106）：用户第一次改动时才写
        static let favoriteFolders2 = "favoriteFolders2"
        /// v0.8 边栏（技术方案第二部分第 3 节，SB-171 至 SB-174、SB-243）：用户的开关（不含自动收起）、宽度、个人收藏、授权记录。
        /// 读写都在 SidebarStore 里，读不出来按默认
        static let sidebarVisible = "sidebarVisible"
        static let sidebarWidth = "sidebarWidth"
        static let sidebarFavorites = "sidebarFavorites"
        static let sidebarGrants = "sidebarGrants"
    }

    /// 三个同名文件开关的默认值：都是开，新装和从旧版本升级的一样（规格 PR-36）。
    /// 只是 `register(defaults:)` 的值，老用户偏好里已经存过的（开或关）照旧。
    /// 测试共用的建模型函数显式关掉三个开关，0.6 的测试按 0.6 的行为跑（技术方案第四部分 3.20）
    static let pairingDefaultOn = true

    /// 已经不用的键名（v0.7 去掉简洁模式，spec SM-20）。老用户的偏好里还有这些键，不能拿来存别的东西；
    /// 代码不读、不写、不删。第一个是 0.5、0.6 的简洁模式开关；中间三个是 0.5 开发期间试用版存过的；
    /// sidebarExpanded 是 0.8 开发版边栏树“展开过的层”（第六部分边栏只有一层后不再用，SB-243）
    static let retiredKeys = ["simpleMode", "featureRating", "featureFilter", "featureEdit", "sidebarExpanded"]

    /// 设置里“默认显示”的选项：沿用上次，或者固定一种
    enum StartFilter: String, CaseIterable, Identifiable {
        case last, all, images, videos
        var id: String { rawValue }
        var title: LocalizedStringResource {
            switch self {
            case .last: "上次的选择"
            case .all: "全部（图片和视频）"
            case .images: "只看图片"
            case .videos: "只看视频"
            }
        }
    }

    /// 隐藏延迟的范围（秒）
    static let hideDelayRange: ClosedRange<Double> = 1...10

    /// 视频播完后从头循环
    var loopVideo: Bool { didSet { defaults.set(loopVideo, forKey: Key.loopVideo) } }
    /// 切到视频时自动播放（PRD：默认停在第一帧）
    var autoplayVideo: Bool { didSet { defaults.set(autoplayVideo, forKey: Key.autoplayVideo) } }
    /// 启动时的“全部 / 图片 / 视频”（旧版的“记住上次的类型”开关并进了这里）
    var startFilter: StartFilter { didSet { defaults.set(startFilter.rawValue, forKey: Key.startFilter) } }
    /// 启动时打开上次的文件夹（否则显示欢迎界面）
    var reopenLastFolder: Bool { didSet { defaults.set(reopenLastFolder, forKey: Key.reopenLastFolder) } }
    /// 鼠标静止一段时间后隐藏控件
    var autoHideControls: Bool { didSet { defaults.set(autoHideControls, forKey: Key.autoHideControls) } }
    /// 隐藏延迟（秒）
    var hideDelay: Double { didSet { defaults.set(hideDelay, forKey: Key.hideDelay) } }
    /// 用当前图片的颜色铺满窗口背景
    /// 只记用户自己的选择，系统开启减弱动态时暂时优先生效。
    var reduceMotion: Bool { didSet { defaults.set(reduceMotion, forKey: Key.reduceMotion) } }

    func reducesMotion(system: Bool) -> Bool { system || reduceMotion }

    var reducesMotion: Bool { reducesMotion(system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }

    var ambientBackground: Bool { didSet { defaults.set(ambientBackground, forKey: Key.ambientBackground) } }
    /// 鼠标滚轮直接缩放（按住 ⌃ 时切换图片）；关闭时反过来
    var scrollZooms: Bool { didSet { defaults.set(scrollZooms, forKey: Key.scrollZooms) } }
    var photoZoomStep: PhotoZoomStep { didSet { defaults.set(photoZoomStep.rawValue, forKey: Key.photoZoomStep) } }
    /// 到达最后一个时循环到第一个（PRD：默认停住）
    var wrapAround: Bool { didSet { defaults.set(wrapAround, forKey: Key.wrapAround) } }
    /// 移到废纸篓前先确认（确认框里勾选“不再询问”会关掉它）
    var confirmBeforeDelete: Bool { didSet { defaults.set(confirmBeforeDelete, forKey: Key.confirmBeforeDelete) } }

    /// 打星后自动跳到下一张（spec R8，默认关）
    var autoAdvanceAfterRating: Bool { didSet { defaults.set(autoAdvanceAfterRating, forKey: Key.autoAdvanceAfterRating) } }
    /// 自动检查更新（spec U7，默认开）
    var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: Key.autoCheckUpdates) } }
    /// 评星时在画面上闪现星级（spec R3a，默认开）
    var flashRatingOnStage: Bool { didSet { defaults.set(flashRatingOnStage, forKey: Key.flashRatingOnStage) } }
    /// 星级保存到哪里（spec S-02）
    var ratingStorage: RatingStorageMode { didSet { defaults.set(ratingStorage.rawValue, forKey: Key.ratingStorage) } }
    /// 第一次为 RAW 创建 .xmp 的提示已经出现过（spec S-17）
    var didShowSidecarHint: Bool { didSet { defaults.set(didShowSidecarHint, forKey: Key.didShowSidecarHint) } }
    var didShowVideoSidecarHint: Bool { didSet { defaults.set(didShowVideoSidecarHint, forKey: Key.didShowVideoSidecarHint) } }
    var didShowCameraPreviewHint: Bool { didSet { defaults.set(didShowCameraPreviewHint, forKey: Key.didShowCameraPreviewHint) } }

    /// 用户上次主动选的视图（spec V6-01）
    var lastViewMode: ViewMode { didSet { defaults.set(lastViewMode.rawValue, forKey: Key.lastViewMode) } }
    /// 打开文件夹时用哪种视图（spec V6-02）
    var openFolderView: OpenFolderView { didSet { defaults.set(openFolderView.rawValue, forKey: Key.openFolderView) } }
    /// 图标视图的缩略图大小（spec V5-03）
    var gridSize: GridSize { didSet { defaults.set(gridSize.rawValue, forKey: Key.gridSize) } }

    /// 大图视图铺满窗口（v0.7 VX-21，默认关）。退出一览时记下，下次打开仍然铺满（VX-27）；
    /// 幻灯片带来的铺满不写这里（VX-28）
    var fillWindow: Bool { didSet { defaults.set(fillWindow, forKey: Key.fillWindow) } }
    /// 第一次打开铺满的提示已经出现过（VX-37）；从幻灯片进入的铺满不算（VX-39）
    var didShowFillHint: Bool { didSet { defaults.set(didShowFillHint, forKey: Key.didShowFillHint) } }
    /// 「同名的 RAW 和 JPEG 合成一项」「实况照片合成一项」「相机的附带文件跟着视频走」（PR-35 至 PR-38）。
    /// 改了以后由改的地方调 BrowserModel.pairingSettingsChanged()（设置页的开关）
    var pairRawJPEG: Bool { didSet { defaults.set(pairRawJPEG, forKey: Key.pairRawJPEG) } }
    var pairLivePhoto: Bool { didSet { defaults.set(pairLivePhoto, forKey: Key.pairLivePhoto) } }
    var moveCompanions: Bool { didSet { defaults.set(moveCompanions, forKey: Key.moveCompanions) } }
    /// 第一次遇到 RAW + JPEG / 实况照片的提示已经出现过（PR-265：显示的那一刻记下，之后永远不再出；新装和升级的都提示）
    var didShowPairHintRaw: Bool { didSet { defaults.set(didShowPairHintRaw, forKey: Key.didShowPairHintRaw) } }
    var didShowPairHintLive: Bool { didSet { defaults.set(didShowPairHintLive, forKey: Key.didShowPairHintLive) } }
    /// 切换照片时保持放大（v0.7 ZM-21，默认开：新装和从 0.6 升级的都是开，ZM-22）。
    /// 关掉时模型里记着的比例和位置立即作废（ZM-23，见 keepZoomOffCount）
    var keepZoom: Bool {
        didSet {
            defaults.set(keepZoom, forKey: Key.keepZoom)
            if oldValue, !keepZoom { keepZoomOffCount += 1 }
        }
    }
    /// 初次使用和恢复默认排序时生效。默认值追上当前排序后，继续跟随设置。
    var defaultSort: ItemSortOrder {
        didSet {
            saveSort(defaultSort, key: Key.defaultSort)
            if sortOverride == defaultSort { sortOverride = nil }
        }
    }

    var sortOverride: ItemSortOrder? {
        didSet { saveSort(sortOverride, key: Key.sortOverride) }
    }
    var dateGrouping: DateGrouping {
        didSet { defaults.set(dateGrouping.rawValue, forKey: Key.dateGrouping) }
    }
    var groupDate: GroupDate {
        didSet { defaults.set(groupDate.rawValue, forKey: Key.groupDate) }
    }
    var groupsNewestFirst: Bool {
        didSet { defaults.set(groupsNewestFirst, forKey: Key.groupsNewestFirst) }
    }

    private func saveSort(_ order: ItemSortOrder?, key: String) {
        guard let order else { defaults.removeObject(forKey: key); return }
        guard let data = try? JSONEncoder().encode(order) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: key)
    }

    /// 幻灯片每张停多久（秒，SL-39）：全应用记一个（SL-40）；读到的不是 2、3、5、10 之一就当 3（技术方案第三部分第 4 节）
    var slideshowInterval: Int { didSet { defaults.set(slideshowInterval, forKey: Key.slideshowInterval) } }
    /// 幻灯片循环播放（SL-96、SL-98），默认不勾
    var slideshowLoop: Bool { didSet { defaults.set(slideshowLoop, forKey: Key.slideshowLoop) } }
    /// 照片配声的选择和用户自己选的那一首（VA6-33）。放映和导出短片共用，只记路径
    var presentationSound: String? { didSet { defaults.set(presentationSound, forKey: Key.presentationSound) } }
    var presentationDate: PhotoDateStyle { didSet { defaults.set(presentationDate.rawValue, forKey: Key.presentationDate) } }
    var presentationMusic: String? { didSet { defaults.set(presentationMusic, forKey: Key.presentationMusic) } }
    /// 幻灯片随机顺序（SL-108、SL-120），默认不勾
    var slideshowShuffle: Bool { didSet { defaults.set(slideshowShuffle, forKey: Key.slideshowShuffle) } }

    /// 常用文件夹（v0.7 TF-01 至 TF-18、v0.8 FV-105 至 FV-108）：按设置里的顺序，第 1、2、3 个对应 ⌥1、⌥2、⌥3。
    /// 是 @Observable 的属性：设置里一改，菜单和快捷键马上跟着变（TF-18）。
    /// 只写新键 favoriteFolders2（init 里赋值不触发 didSet，所以只有用户改动时才写）；0.7 的旧键永远不写、不删
    var favoriteFolders: [FavoriteFolder] {
        didSet { defaults.set(FavoriteFolders.encode(favoriteFolders), forKey: Key.favoriteFolders2) }
    }

    /// 读常用文件夹的顺序（技术方案第三部分第 3 节）：新键有值就只读新键（读不出来当一个都没设，不回头读旧键）；
    /// 没有新键（从 0.7 升级、还没在 0.8 里改过）读旧键，每个都是固定的、移动，卷标识照旧（FV-107）
    static func loadFavoriteFolders(_ defaults: UserDefaults) -> [FavoriteFolder] {
        if defaults.object(forKey: Key.favoriteFolders2) != nil {
            return FavoriteFolders.decodeV2(defaults.data(forKey: Key.favoriteFolders2))
        }
        return FavoriteFolders.decode(defaults.data(forKey: Key.favoriteFolders))
    }

    nonisolated static func validInterval(_ value: Int) -> Int {
        SlideshowSession.intervals.contains(value) ? value : SlideshowSession.defaultInterval
    }

    /// 读不出来（没存过、不是 JSON、方式不认识）当成名称升序（技术方案第三部分第 4 节）
    nonisolated static func decodeSort(_ text: String?) -> ItemSortOrder {
        decodeSortOverride(text) ?? .nameAscending
    }

    nonisolated private static func decodeSortOverride(_ text: String?) -> ItemSortOrder? {
        guard let text else { return nil }
        return try? JSONDecoder().decode(ItemSortOrder.self, from: Data(text.utf8))
    }

    /// 「保持放大」被关掉过几次（只在内存）：BrowserModel.zoomCarry 只认关掉之后记的
    @ObservationIgnored private(set) var keepZoomOffCount = 0

    /// 三个开关合在一起（列表分组读它）
    var pairing: PairingSettings {
        PairingSettings(rawPlusJPEG: pairRawJPEG, livePhoto: pairLivePhoto, companions: moveCompanions)
    }

    /// 「复制到 / 移动到文件夹」上次选的目标文件夹，选文件夹面板默认停在这里（spec R9-02）
    var lastTransferFolder: URL? {
        get { defaults.string(forKey: Key.lastTransferFolder).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { defaults.set(newValue?.path, forKey: Key.lastTransferFolder) }
    }

    /// 打开一个文件夹时该用哪种视图（spec V6-03）
    var viewModeForFolder: ViewMode {
        switch openFolderView {
        case .last: lastViewMode
        case .gallery: .gallery
        case .grid: .grid
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// 设置所在的存储（v0.8 边栏的设置由 SidebarStore 读写，和其他设置同一个域；测试里是各自的套件）
    var store: UserDefaults { defaults }
    /// 设置存放的域名（判断“以前用过一览”时只看这个域，不看全局域）
    @ObservationIgnored private let domainName: String?

    init(defaults: UserDefaults, domainName: String? = nil) {
        self.defaults = defaults
        self.domainName = domainName
        defaults.register(defaults: [
            Key.loopVideo: false,
            Key.autoplayVideo: false,
            Key.rememberFilter: true,
            Key.wrapAround: false,
            Key.reopenLastFolder: true,
            Key.autoHideControls: false,  // 默认不自动隐藏控件（用户反馈：按钮自己消失不顺手）
            Key.hideDelay: 2.0,
            Key.reduceMotion: false,
            Key.ambientBackground: true,
            Key.scrollZooms: false,
            Key.confirmBeforeDelete: true,
            Key.autoAdvanceAfterRating: false,
            Key.flashRatingOnStage: true,
            Key.autoCheckUpdates: true,
            Key.didShowSidecarHint: false,
            Key.fillWindow: false,
            Key.didShowFillHint: false,
            Key.pairRawJPEG: Self.pairingDefaultOn,
            Key.pairLivePhoto: Self.pairingDefaultOn,
            Key.moveCompanions: Self.pairingDefaultOn,
            Key.didShowPairHintRaw: false,
            Key.didShowPairHintLive: false,
            Key.keepZoom: true,
        ])
        loopVideo = defaults.bool(forKey: Key.loopVideo)
        autoplayVideo = defaults.bool(forKey: Key.autoplayVideo)
        // 旧版存的是“记住上次的类型”开关
        if let raw = defaults.string(forKey: Key.startFilter), let value = StartFilter(rawValue: raw) {
            startFilter = value
        } else {
            startFilter = defaults.bool(forKey: Key.rememberFilter) ? .last : .all
        }
        reopenLastFolder = defaults.bool(forKey: Key.reopenLastFolder)
        autoHideControls = defaults.bool(forKey: Key.autoHideControls)
        hideDelay = min(max(defaults.double(forKey: Key.hideDelay), Self.hideDelayRange.lowerBound), Self.hideDelayRange.upperBound)
        reduceMotion = defaults.bool(forKey: Key.reduceMotion)
        ambientBackground = defaults.bool(forKey: Key.ambientBackground)
        scrollZooms = defaults.bool(forKey: Key.scrollZooms)
        photoZoomStep = PhotoZoomStep(rawValue: defaults.integer(forKey: Key.photoZoomStep)) ?? .presets
        wrapAround = defaults.bool(forKey: Key.wrapAround)
        confirmBeforeDelete = defaults.bool(forKey: Key.confirmBeforeDelete)
        autoAdvanceAfterRating = defaults.bool(forKey: Key.autoAdvanceAfterRating)
        flashRatingOnStage = defaults.bool(forKey: Key.flashRatingOnStage)
        autoCheckUpdates = defaults.bool(forKey: Key.autoCheckUpdates)
        ratingStorage = defaults.string(forKey: Key.ratingStorage).flatMap(RatingStorageMode.init(rawValue:)) ?? .sidecar
        didShowSidecarHint = defaults.bool(forKey: Key.didShowSidecarHint)
        didShowVideoSidecarHint = defaults.bool(forKey: Key.didShowVideoSidecarHint)
        didShowCameraPreviewHint = defaults.bool(forKey: Key.didShowCameraPreviewHint)
        lastViewMode = defaults.string(forKey: Key.lastViewMode).flatMap(ViewMode.init(rawValue:)) ?? .gallery
        openFolderView = defaults.string(forKey: Key.openFolderView).flatMap(OpenFolderView.init(rawValue:)) ?? .last
        gridSize = GridSize(rawValue: defaults.integer(forKey: Key.gridSize)) ?? .default
        fillWindow = defaults.bool(forKey: Key.fillWindow)
        didShowFillHint = defaults.bool(forKey: Key.didShowFillHint)
        pairRawJPEG = defaults.bool(forKey: Key.pairRawJPEG)
        pairLivePhoto = defaults.bool(forKey: Key.pairLivePhoto)
        moveCompanions = defaults.bool(forKey: Key.moveCompanions)
        didShowPairHintRaw = defaults.bool(forKey: Key.didShowPairHintRaw)
        didShowPairHintLive = defaults.bool(forKey: Key.didShowPairHintLive)
        keepZoom = defaults.bool(forKey: Key.keepZoom)
        let baseSort = Self.decodeSort(defaults.string(forKey: Key.defaultSort))
        let override = Self.decodeSortOverride(defaults.string(forKey: Key.sortOverride))
        let unit = defaults.string(forKey: Key.dateGrouping).flatMap(DateGrouping.init(rawValue:)) ?? .none
        var newest = defaults.object(forKey: Key.groupsNewestFirst) as? Bool ?? true
        var date = defaults.string(forKey: Key.groupDate).flatMap(GroupDate.init(rawValue:)) ?? .automatic
        // VA5-109。以前没有单独的分组日期，按时间排序时日期和组的先后都跟着排序走，升级时照那时的样子记下，只做一次。
        if defaults.object(forKey: Key.groupDate) == nil, unit != .none {
            let sort = override ?? baseSort
            date = GroupDate(sort: sort.key)
            if sort.key.isTime { newest = !sort.ascending }
            defaults.set(date.rawValue, forKey: Key.groupDate)
            defaults.set(newest, forKey: Key.groupsNewestFirst)
        }
        defaultSort = baseSort
        sortOverride = override
        dateGrouping = unit
        groupsNewestFirst = newest
        groupDate = date
        slideshowInterval = Self.validInterval(defaults.integer(forKey: Key.slideshowInterval))
        slideshowLoop = defaults.bool(forKey: Key.slideshowLoop)
        presentationSound = defaults.string(forKey: Key.presentationSound)
        presentationMusic = defaults.string(forKey: Key.presentationMusic)
        presentationDate = defaults.string(forKey: Key.presentationDate).flatMap(PhotoDateStyle.init(rawValue:)) ?? .none
        slideshowShuffle = defaults.bool(forKey: Key.slideshowShuffle)
        favoriteFolders = Self.loadFavoriteFolders(defaults)
    }

    /// 上次运行的版本号；nil = 没记过（全新安装，或 v0.2 及更早）
    var lastLaunchedVersion: String? { defaults.string(forKey: Key.lastLaunchedVersion) }

    /// 要不要显示「0.5 的新变化」（spec T5-01）：从低于 0.5.0 的版本升级到 0.5.0 及以后，第一次启动。全新安装不显示
    static func showsWhatsNew05(previous: String?, current: String, upgradedFromV02: Bool) -> Bool {
        guard current.compare("0.5.0", options: .numeric) != .orderedAscending else { return false }
        if let previous { return previous.compare("0.5.0", options: .numeric) == .orderedAscending }
        return upgradedFromV02
    }

    /// 从 v0.2 升级后第一次启动（spec K-10）：以前用过（存过任何设置或最近打开）、但没记过版本号。
    /// 调用一次后记下当前版本，之后都返回 false
    func consumeUpgradeFromV02(currentVersion: String) -> Bool {
        let previous = defaults.string(forKey: Key.lastLaunchedVersion)
        defaults.set(currentVersion, forKey: Key.lastLaunchedVersion)
        guard previous == nil else { return false }
        let domain = defaults.persistentDomain(forName: domainName ?? AppDefaults.domainName) ?? [:]
        let usedBefore = [MediaFilter.defaultsKey, Key.startFilter, Key.wrapAround, Key.autoHideControls,
                          Key.confirmBeforeDelete, Key.scrollZooms, RecentFolders.defaultsKey]
            .contains { domain[$0] != nil }
        return usedBefore
    }

    /// 启动时的类型
    func initialFilter() -> MediaFilter {
        switch startFilter {
        case .last: defaults.string(forKey: MediaFilter.defaultsKey).flatMap(MediaFilter.init(rawValue:)) ?? .all
        case .all: .all
        case .images: .images
        case .videos: .videos
        }
    }

    /// 滚轮这一下是缩放还是切换（按住 ⌃ 或 ⌘ 时反过来）
    func scrollShouldZoom(modifierPressed: Bool) -> Bool {
        scrollZooms != modifierPressed
    }

    func saveFilter(_ filter: MediaFilter) {
        defaults.set(filter.rawValue, forKey: MediaFilter.defaultsKey)
    }
}

/// 设置和最近打开存放的位置。
/// 测试和截图时可以用启动参数 `--defaults-suite=名字` 换一个独立的存储，不影响真实数据
@MainActor
enum AppDefaults {
    nonisolated static let isTestHost: Bool = {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
    }()

    private static let suiteName: String? = {
        let prefix = "--defaults-suite="
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }) {
            let name = String(arg.dropFirst(prefix.count))
            if !name.isEmpty, !isTestHost || (name != Bundle.main.bundleIdentifier && name != "com.yilan.viewer") {
                return name
            }
        }
        return isTestHost ? "yilan-test-" + UUID().uuidString : nil
    }()

    static let domainName = suiteName ?? Bundle.main.bundleIdentifier ?? "com.yilan.viewer"

    static let store: UserDefaults = {
        guard let name = suiteName,
              let suite = UserDefaults(suiteName: name) else { return .standard }
        // 跑单元测试时一览是测试宿主（测试方案里给的是 yilan-test-host）：每次启动先清空这个套件，从新装的样子开始。
        // 不清的话，上一轮测试、或者别人用同一个套件启动的一览留下的边栏开关、最近打开、常用文件夹会带进来，
        // 读真实菜单栏的测试（MenuSnapshotTests.menuBar）就时过时不过。只清启动参数指定的套件，不碰真实设置
        if isTestHost {
            suite.removePersistentDomain(forName: name)
        }
        return suite
    }()

    /// 一览自己的数据文件（folder-memory.json）放哪：~/Library/Application Support/<程序标识>/。
    /// 带 --defaults-suite=名字 时放临时目录下以套件名命名的文件夹，不碰真实数据；
    /// 跑单元测试（一览是宿主程序）时返回 nil，FolderMemory 只在内存里
    static let dataDirectory: URL? = {
        if isTestHost { return nil }
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--defaults-suite=") }),
           let name = arg.split(separator: "=", maxSplits: 1).last.map(String.init), !name.isEmpty {
            return FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.yilan.viewer", isDirectory: true)
    }()
}

/// 上下切换的目标位置（到头停住，或者循环）
enum Navigation {
    static func target(from index: Int, delta: Int, count: Int, wrap: Bool) -> Int? {
        guard count > 0 else { return nil }
        let next = index + delta
        if (0..<count).contains(next) { return next }
        guard wrap, count > 1 else { return nil }
        return (next % count + count) % count
    }
}
