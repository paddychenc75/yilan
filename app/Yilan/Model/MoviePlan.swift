import Foundation

/// 只存本次实际用到的媒体，不从当前网格补邻片。没选显示日期或没有拍摄时间时 date 为 nil。
struct MoviePhoto: Sendable, Equatable {
    let item: MediaItem
    var date: PhotoDate?
    let rotation: Int
}

/// 一轮固定长度的短片。预览、拖动与写入均用帧号寻址，不录屏。
struct MoviePlan: Sendable, Equatable {
    let photos: [MoviePhoto]
    let interval: Int
    let width: Int
    let height: Int
    let effect: ViewingEffect
    let reduceMotion: Bool
    let caption: String
    let score: PresentationScore?
    let volume: Float
    /// 用户自己的音乐。`score` 仍是它读不了时换回的那一首
    var music: URL?
    var ambientBackground = true

    var fps: Int { 30 }
    var duration: Double { Double(photos.count * interval) }
    var frameCount: Int { photos.count * interval * fps }
    func frame(at time: Double) -> Int {
        min(max(0, frameCount - 1), Int(max(0, min(time, duration)) * Double(fps)))
    }
}

/// 同一批新增项按网格顺序记。只有用户真的改变勾选才更新，临时右键、预览、筛选不改历史。
struct MoviePickOrder {
    private(set) var urls: [URL] = []

    mutating func rename(_ map: [URL: URL]) { urls = urls.map { map[$0] ?? $0 } }

    mutating func record(_ selected: Set<URL>, hidden: Set<URL>, in items: [MediaItem]) {
        urls.removeAll { !selected.contains($0) && !hidden.contains($0) }
        let added = selected.subtracting(urls)
        if added.count == 1, let url = added.first {
            urls.append(url)
        } else if !added.isEmpty {
            urls.append(contentsOf: items.lazy.map(\.url).filter(added.contains))
        }
    }
}

/// 保留起播时允许的整组照片。中途加入目录的内容不进入短片。
struct MovieRange: Sendable, Equatable {
    let urls: Set<URL>
    let picked: Bool
    let skipped: Int
}

struct MovieScope: Sendable {
    enum Order: CaseIterable {
        case grid, date, picked, beginning
    }
    let source: [MediaItem]
    let grid: [MediaItem]
    let picked: Bool
    let shuffled: Bool
    let skippedVideos: Int
    let skippedOthers: Int
    let wrappedPhotos: Int
    let pickOrder: [URL]

    /// 先定位当前张，再绕回开头，最后移除视频。放映队列可能从中途开始，短片仍含之前的照片。
    init(items: [MediaItem], range: MovieRange?, pickOrder: [URL], start: URL?,
         shuffle: [URL]?, unavailable: Set<URL>) {
        let allowed = range.map { BrowserModel.selectedInOrder(items, $0.urls) } ?? items
        let usable = allowed.filter { !unavailable.contains($0.url) }
        self.pickOrder = pickOrder
        picked = range?.picked ?? false
        shuffled = shuffle != nil
        skippedOthers = (range?.urls.count ?? items.count) + (range?.skipped ?? 0) - usable.count
        skippedVideos = usable.count { $0.kind == .video }
        grid = usable.filter { $0.kind == .image }
        let ordered = shuffle.map { Self.ordered(usable, by: $0) } ?? usable
        let index = start.flatMap { url in ordered.firstIndex { $0.url == url } } ?? 0
        let before = ordered.prefix(index).filter { $0.kind == .image }
        wrappedPhotos = before.count
        source = ordered.dropFirst(index).filter { $0.kind == .image } + before
    }

    private static func ordered(_ items: [MediaItem], by urls: [URL]) -> [MediaItem] {
        var remaining = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
        return urls.compactMap { remaining.removeValue(forKey: $0) } + items.filter { remaining[$0.url] != nil }
    }

    func arranged(_ order: Order, dates: [URL: Double]) -> [MediaItem] {
        switch order {
        case .grid: source
        case .beginning: grid
        case .picked: Self.ordered(source, by: pickOrder)
        case .date: source.sorted { (dates[$0.url] ?? .infinity) < (dates[$1.url] ?? .infinity) }
        }
    }
}

extension BrowserModel {
    var movieScope: MovieScope {
        let show = slideshow
        var unavailable = show?.movieFailures ?? []
        if failure != nil, let url = failureItem?.url { unavailable.insert(url) }
        let range = show == nil ? presentationSelection.map { MovieRange(urls: $0, picked: true, skipped: 0) } : show?.movieRange
        return MovieScope(items: items, range: range,
                          pickOrder: moviePicks.urls, start: show?.showing,
                          shuffle: show?.deck.map { $0.played + $0.remaining },
                          unavailable: unavailable)
    }
}
