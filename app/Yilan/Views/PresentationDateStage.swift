import SwiftUI

/// 日期在变时逐帧画，停下来就不再刷新
private struct DateCueTimeline<Content: View>: View {
    let cue: PhotoDateCue
    let end: Double
    @ViewBuilder let content: (Double) -> Content
    @State private var moving = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !moving)) { _ in
            content(ProcessInfo.processInfo.systemUptime)
        }
        .task(id: cue) {
            let rest = end - ProcessInfo.processInfo.systemUptime
            moving = rest > 0
            guard rest > 0 else { return }
            try? await Task.sleep(for: .seconds(rest + 0.05))
            if !Task.isCancelled { moving = false }
        }
    }
}

/// 环幕写日期时用的展墙，和短片同一面（画板 1182）。照片的模糊底有亮有暗，字压在上面看不清
struct HallDateWall: View {
    var body: some View {
        GeometryReader { geo in
            let unit = max(geo.size.width / 1920, geo.size.height / 1080)
            RadialGradient(colors: [Color(hex: 0x3b3935), Color(hex: 0x0a0a0a)], center: .init(x: 0.5, y: 470 / 1080),
                           startRadius: 50 * unit, endRadius: 1030 * unit)
        }
        .allowsHitTesting(false)
    }
}

/// 环幕：写在照片上方的展墙上，画在展板后面（VA6-45）
struct WallDateLayer: View {
    let model: BrowserModel
    let size: CGSize
    /// 特效画面上边离窗口上边
    var top: CGFloat = StageLayout.barGap

    var body: some View {
        if model.slideshow != nil, model.presentationOptions.date != .none {
            let frame = HallLayout(size: size).frame
            DateCueTimeline(cue: model.presentationOptions.cue, end: model.presentationOptions.cue.wallEnd) { now in
                DateMarkLayer(date: model.presentationOptions.cue.wall(at: now)) { c, levels, area in
                    for level in levels {
                        DateMark.wall(c, level, photo: CGRect(x: (area.width - frame.width) / 2, y: (size.height - frame.height) / 2,
                                                              width: frame.width, height: frame.height), top: area.height)
                    }
                }
            }
            .frame(width: size.width, height: size.height + top)
            .offset(y: -top / 2)
            .allowsHitTesting(false)
        }
    }
}

/// 无特效：换月时在照片左下出现一次（VA6-47）
struct TitleDateLayer: View {
    let model: BrowserModel
    /// 照片在这一层里的位置，左上原点
    let photo: CGRect?
    let size: CGSize
    /// 控制条和底片此刻占的地方，碰到就先淡出（VA6-52）
    let covers: [CGRect]
    @State private var places: [URL: Place] = [:]

    private struct Place {
        var photo: CGRect
        let bright: Bool
    }

    var body: some View {
        if model.slideshow != nil, model.presentationDateKey.scene == .plain, model.presentationOptions.date != .none {
            let url = model.presentationDateKey.url
            let cue = model.presentationOptions.cue
            DateCueTimeline(cue: cue, end: cue.titleEnd) { now in
                let titles = cue.titles(at: now)
                ZStack {
                    if let old = titles.leaving, let place = old.url.flatMap({ places[$0] }) { title(old, place) }
                    // 只画给它自己那一张
                    if let new = titles.current, new.url == url, let place = url.flatMap({ places[$0] }) { title(new, place) }
                }
                .frame(width: size.width, height: size.height)
            }
            .onChange(of: Spot(url: url, photo: photo, date: model.presentationDateKey.date), initial: true) { _, spot in place(spot) }
            .allowsHitTesting(false)
            .transition(.identity)
        }
    }

    private struct Spot: Equatable {
        let url: URL?
        let photo: CGRect?
        let date: PhotoDate?
    }

    private var unit: CGFloat { min(size.width / 1920, size.height / 1080) }
    private var screen: CGRect { CGRect(origin: .zero, size: size) }

    /// 亮不亮每张只算一次，解码出更清楚的画面时字的颜色不跳
    private func place(_ spot: Spot) {
        guard let url = spot.url, let rect = spot.photo, let date = spot.date else { return }
        let flipped = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        let known = places[url]?.bright
        let spot = DateMark.Title(date, photo: flipped, screen: screen, unit: unit)
        let outside = spot.area != flipped
        // 照片太窄、字落在旁边的模糊底上时，按模糊底量；没开环境光背景时那里是黑的
        let bright = known ?? (outside ? ambientBright(spot.sample) : (model.displayed?.image ?? model.placeholder).map {
            DateMark.isBright($0, turns: model.stageRotation, photo: flipped, area: spot.sample)
        })
        guard let bright else { return }
        // 只留这一张和刚换走的那一张
        let old = model.presentationOptions.cue.titles(at: ProcessInfo.processInfo.systemUptime).leaving?.url
        places = places.filter { $0.key == old }
        places[url] = Place(photo: flipped, bright: bright)
    }

    private func ambientBright(_ sample: CGRect) -> Bool {
        guard model.settings.ambientBackground, !ShotHooks.ambientOff, let image = model.ambient else { return false }
        return DateMark.isBright(image, photo: AmbientBackdrop.imageFrame(size), area: sample)
    }

    private func title(_ level: PhotoDateCue.Level, _ place: Place) -> some View {
        let ink = DateMark.Title(level.date, photo: place.photo, screen: screen, unit: unit).ink
        let box = CGRect(x: ink.minX, y: size.height - ink.maxY, width: ink.width, height: ink.height)
        let covered = covers.contains { $0.intersects(box) }
        return DateMarkLayer(date: level) { c, level, _ in
            DateMark.title(c, level, photo: place.photo, screen: screen, bright: place.bright, unit: unit)
        }
        .opacity(covered ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: covered)
    }
}
