import Foundation
import Testing
@testable import Yilan

@MainActor
@Suite("放映时显示拍摄日期（VA6-37 至 VA6-52）")
struct PhotoDateTests {
    private func clock(_ text: String) throws -> Double {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return try #require(f.date(from: text)).timeIntervalSince1970
    }

    @Test("按拍摄地的当地日期取，月和日补零；没有拍摄时间或选了不显示时没有")
    func parts() throws {
        #expect(PhotoDate(clock: try clock("2025-10-18 00:00:00"), style: .day)?.dotted == "2025.10.18")
        #expect(PhotoDate(clock: try clock("2025-01-02 23:59:59"), style: .day)?.dotted == "2025.01.02")
        #expect(PhotoDate(clock: try clock("2025-12-31 23:59:59"), style: .month)?.dotted == "2025.12")
        #expect(PhotoDate(clock: try clock("1969-07-20 20:17:00"), style: .day)?.dotted == "1969.07.20")
        #expect(PhotoDate(clock: nil, style: .day) == nil && PhotoDate(clock: .infinity, style: .day) == nil)
        #expect(PhotoDate(clock: 0, style: .none) == nil)
    }

    @Test("默认不显示，改了就记住，认不出的旧值按不显示；放映和导出短片是同一个设置")
    func setting() throws {
        let name = "yilan.photo-date.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let options = PresentationOptions()
        options.readSound(AppSettings(defaults: defaults))
        #expect(options.date == .none)
        options.date = .day
        let next = PresentationOptions()
        next.readSound(AppSettings(defaults: defaults))
        #expect(next.date == .day)
        defaults.set("week", forKey: AppSettings.Key.presentationDate)
        #expect(AppSettings(defaults: defaults).presentationDate == .none)
    }

    @Test("只在放映中有；没读到时提前读，索引读到后以索引为准；没有拍摄时间的不顶替；退出就没了")
    func slideshow() async throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try T5.model(folder)
        let first = m.items[0].url, second = m.items[1].url
        m.presentationOptions.date = .day
        m.captureRecords = [first: CaptureRecord(wallClock: try clock("2025-10-18 09:00:00")), second: CaptureRecord()]
        #expect(m.presentationDate(for: first) == nil && m.presentationDateNeeds.isEmpty)
        m.startSlideshow(from: m.items[0])
        try #require(m.slideshow != nil)
        #expect(m.presentationDate(for: first)?.dotted == "2025.10.18")
        #expect(m.presentationDate(for: second) == nil && m.presentationDate(for: nil) == nil)
        m.captureRecords[first] = nil
        #expect(m.presentationDate(for: first) == nil)
        #expect(m.presentationDateNeeds.map(\.url).contains(first) && !m.presentationDateNeeds.map(\.url).contains(second))
        await m.readPresentationDates(m.presentationDateNeeds)
        #expect(m.presentationDateNeeds.isEmpty)
        let real = await CaptureReader.read(m.items[0]).wallClock
        #expect(m.presentationDate(for: first) == PhotoDate(clock: real, style: .day))
        m.captureRecords[first] = CaptureRecord(wallClock: try clock("2001-02-03 09:00:00"))
        #expect(m.presentationDate(for: first)?.dotted == "2001.02.03")
        m.presentationOptions.date = .none
        #expect(m.presentationDate(for: first) == nil && m.presentationDateNeeds.isEmpty)
        m.presentationOptions.date = .month
        #expect(m.presentationDate(for: first)?.dotted == "2001.02")
        m.stopSlideshow()
        #expect(m.presentationDate(for: first) == nil)
    }

    private func date(_ text: String?, _ style: PhotoDateStyle = .month) throws -> PhotoDate? {
        PhotoDate(clock: try text.map { try clock($0 + " 09:00:00") }, style: style)
    }
    private func url(_ i: Int) -> URL { URL(fileURLWithPath: "/tmp/\(i).jpg") }

    @Test("VA6-45：年和月日分开写，中文月和日不补零，英文写月份名")
    func words() throws {
        let month = try #require(try date("2025-01-02")), day = try #require(try date("2025-10-08", .day))
        #expect(month.words(chinese: true) == ("2025", "1月") && day.words(chinese: true) == ("2025", "10月8日"))
        #expect(month.words(chinese: false) == ("2025", "January") && day.words(chinese: false) == ("2025", "October 8"))
    }

    @Test("VA6-46：同月字不动，换月先暗后亮，没有拍摄时间空着；中途翻回去从现在的亮度接着亮")
    func wall() throws {
        let may = try #require(try date("2025-05-01")), june = try #require(try date("2025-06-01"))
        var cue = PhotoDateCue()
        cue.turn(to: may, url: url(1), at: 0, hold: 2.4)
        #expect(cue.wall(at: 0).map(\.alpha) == [1])
        cue.turn(to: try date("2025-05-30"), url: url(2), at: 5, hold: 2.4)
        for t in [5, 5.1, 5.3, 6] { #expect(cue.wall(at: t) == [.init(date: may, url: nil, alpha: 1)]) }
        cue.turn(to: june, url: url(3), at: 10, hold: 2.4)
        #expect(cue.wall(at: 10.15).map(\.date) == [may])
        #expect(cue.wall(at: 10.3).isEmpty)
        #expect(cue.wall(at: 10.6).map(\.date) == [june])
        #expect(cue.wall(at: 10.91) == [.init(date: june, url: nil, alpha: 1)] && abs(cue.wallEnd - 10.9) < 0.001 && abs(cue.titleEnd - 13.6) < 0.001)
        // 0.15 秒时又翻回去
        cue.turn(to: may, url: url(2), at: 15, hold: 2.4)
        let half = cue.wall(at: 15.15)
        cue.turn(to: june, url: url(3), at: 15.15, hold: 2.4)
        #expect(cue.wall(at: 15.15) == half && half.map(\.date) == [june])
        cue.turn(to: nil, url: url(4), at: 20, hold: 2.4)
        #expect(cue.wall(at: 20.1).map(\.date) == [june] && cue.wall(at: 20.3).isEmpty && cue.wall(at: 30).isEmpty)
        // 选年月日按天比
        var days = PhotoDateCue()
        days.turn(to: try date("2025-05-01", .day), url: url(1), at: 0, hold: 2.4)
        days.turn(to: try date("2025-05-02", .day), url: url(2), at: 5, hold: 2.4)
        #expect(days.wall(at: 5.3).isEmpty)
    }

    @Test("VA6-48：2、3、5、10 秒各档的淡入、全显和淡出", arguments: [(2, Double.infinity), (3, 1.6), (5, 2.4), (10, 3)])
    func timing(interval: Int, hold: Double) throws {
        #expect(PhotoDateCue.hold(interval) == hold)
        #expect(PhotoDateCue.hold(interval, video: true) == (interval == 2 ? 1.6 : hold))
        var cue = PhotoDateCue()
        cue.turn(to: try date("2025-05-01"), url: url(1), at: 100, hold: hold)
        func alpha(_ t: Double) -> Double { cue.titles(at: 100 + t).current?.alpha ?? 0 }
        #expect(alpha(0.19) == 0 && alpha(0.4) > 0.4 && alpha(0.4) < 0.6 && alpha(0.61) == 1)
        if hold.isFinite {
            #expect(alpha(0.59 + hold) > 0.99 && alpha(0.9 + hold) < 0.6 && alpha(1.21 + hold) == 0)
            #expect(1.2 + hold <= Double(interval))
        } else {
            #expect(alpha(2) == 1)
            cue.turn(to: nil, url: url(2), at: 102, hold: hold)
            #expect(cue.titles(at: 102.08).leaving?.url == url(1) && cue.titles(at: 102.17).leaving == nil)
        }
    }

    @Test("VA6-47、49、51：同月和隔着没有时间的不重复，手动换片旧字当场没有，减弱动态没有渐变")
    func titles() throws {
        var cue = PhotoDateCue()
        let list = [nil, "2025-05-01", "2025-05-09", nil, "2025-05-20", "2025-06-01", "2025-05-20"]
        var shown: [Int] = []
        for (i, text) in list.enumerated() {
            cue.turn(to: try date(text), url: url(i), at: Double(i * 5), hold: 2.4)
            if let now = cue.titles(at: Double(i * 5) + 1).current { #expect(now.url == url(i)); shown.append(i) }
        }
        #expect(shown == [1, 5, 6])
        // 连续快速手动换：任何时候只会有这一张的字
        for i in 0..<20 {
            let t = 100 + Double(i) * 0.05
            cue.turn(to: try date(i % 2 == 0 ? "2024-01-01" : "2024-02-01"), url: url(i), at: t, hold: .infinity, soft: false)
            let now = cue.titles(at: t + 0.04)
            #expect(now.leaving == nil && (now.current == nil || now.current?.url == url(i)))
            #expect(cue.wall(at: t + 0.04).count <= 2)
        }
        var still = PhotoDateCue()
        still.turn(to: try date("2025-05-01"), url: url(1), at: 0, hold: 1.6, reduced: true)
        still.turn(to: try date("2025-06-01"), url: url(2), at: 5, hold: 1.6, reduced: true)
        for t in stride(from: 5.0, to: 8, by: 0.07) {
            #expect(still.wall(at: t).map(\.alpha) == [1])
            #expect(still.titles(at: t).leaving == nil && [nil, 1].contains(still.titles(at: t).current?.alpha))
        }
    }

    @Test("VA6-49、50：放映里往回翻、换特效、重新开播，都不留别的照片的日期")
    func turning() async throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try T5.model(folder)
        await T5.waitFor { m.captureComplete }
        let days = ["2025-05-01", "2025-06-01", nil]
        m.captureRecords = Dictionary(uniqueKeysWithValues: try zip(m.items, days).map { ($0.url, CaptureRecord(wallClock: try $1.map { try clock($0 + " 09:00:00") })) })
        m.presentationOptions.date = .month
        m.viewingEffect = .hall
        m.startSlideshow(from: m.items[0])
        var old = PresentationDateKey()
        func sync() {
            let new = m.presentationDateKey
            if new != old { m.turnPresentationDate(from: old, to: new, reduced: true) }
            old = new
        }
        func onWall() -> [String] { m.presentationOptions.cue.wall(at: ProcessInfo.processInfo.systemUptime).map(\.date.dotted) }
        sync()
        #expect(onWall() == ["2025.05"])
        m.next(); sync()
        #expect(onWall() == ["2025.06"])
        m.next(); sync()
        #expect(onWall().isEmpty)
        m.previous(); sync()
        #expect(onWall() == ["2025.06"])
        // 换到无特效：不补放当前日期
        m.viewingEffect = .plain
        await T5.waitFor { m.displayedItem == m.current }
        sync()
        #expect(old.scene == .plain && old.url == m.items[1].url)
        #expect(m.presentationOptions.cue.titles(at: ProcessInfo.processInfo.systemUptime + 1).current == nil)
        m.viewingEffect = .hall; sync()
        #expect(onWall() == ["2025.06"])
        // 循环回到开头、随机播放、一口气连翻：墙上永远是眼前这一张的
        let expected = Dictionary(uniqueKeysWithValues: zip(m.items.map(\.url), ["2025.05", "2025.06", nil]))
        func matches() -> Bool { onWall() == [m.current.flatMap { expected[$0.url] ?? nil }].compactMap { $0 } }
        m.toggleSlideshowLoop()
        for _ in 0..<7 { m.next(); sync(); #expect(matches()) }
        m.toggleSlideshowShuffle()
        for step in 0..<12 { step % 4 == 3 ? m.previous() : m.next(); sync(); #expect(matches()) }
        m.stopSlideshow()
        #expect(m.presentationDateKey == PresentationDateKey())
        m.startSlideshow(from: m.items[0])
        #expect(m.presentationOptions.cue == PhotoDateCue() && m.presentationOptions.cueURL == nil)
        m.stopSlideshow()
    }
}
