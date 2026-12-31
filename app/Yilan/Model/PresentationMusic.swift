import AVFoundation
import AppKit
import UniformTypeIdentifiers

/// 照片配声选的是哪一种（VA6-32 至 36）。放映和导出短片共用一个选择。
enum PresentationSound: Equatable, Sendable {
    case follow
    case score(PresentationScore)
    /// 用户自己选的那一首，文件另记在 `PresentationOptions.music`
    case music

    /// 设置里存的写法
    var stored: String {
        switch self {
        case .follow: "follow"
        case .score(let score): score.rawValue
        case .music: "music"
        }
    }

    init(stored: String?) {
        switch stored {
        case "music": self = .music
        default: self = stored.flatMap(PresentationScore.init(rawValue:)).map(Self.score) ?? .follow
        }
    }
}

/// 用户自己的音乐文件。只读取，不复制、不改写。
enum MusicFile {
    /// 读不了或途中断开。调用方据此换回自带配乐，不中断放映和导出
    struct Unreadable: Error { let url: URL }

    static func exists(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && !folder.boolValue
    }

    /// 选文件时先真的解一小段，放映和导出两条路都要能打开。磁盘可能慢，不在主线程上做
    static func playable(_ url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let track = try? MusicTrack(url), (try? track.probe()) != nil else { return false }
            return (try? AVAudioPlayer(contentsOf: url)) != nil
        }.value
    }

    static func missing(_ url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) { !exists(url) }.value
    }

    /// 提示条里的文件名，太长省略中间，留住结尾和格式
    static func shortName(_ url: URL, limit: Int = 30) -> String {
        let name = url.lastPathComponent
        guard name.count > limit else { return name }
        let tail = limit / 3
        return name.prefix(limit - tail - 1) + "…" + name.suffix(tail)
    }
}

/// 照片配声菜单（画板 1133 至 1136）。放映选项、放映条和导出短片用的是同一份。
@MainActor struct ScoreMenu {
    enum Pick: Equatable { case sound(PresentationSound), chooseFile }

    let options: PresentationOptions
    let effect: ViewingEffect

    var rows: [YilanOption] {
        var rows = [YilanOption(title: String(localized: "跟随特效"), detail: PresentationScore(effect: effect).title)]
        rows += PresentationScore.allCases.map { YilanOption(title: $0.title, detail: $0.detail) }
        if let music = options.music {
            rows.append(YilanOption(title: music.lastPathComponent,
                                    detail: options.musicMissing ? String(localized: "找不到这个文件") : String(localized: "你选的音乐"),
                                    enabled: !options.musicMissing, isFile: true, separated: true, pinned: true))
        }
        rows.append(YilanOption(title: options.music == nil ? String(localized: "选择音乐") : String(localized: "换一首"),
                                symbol: "music.note", separated: options.music == nil, pinned: true, isAction: true))
        return rows
    }

    var selected: Int {
        switch options.sound {
        case .follow: 0
        case .score(let score): 1 + (PresentationScore.allCases.firstIndex(of: score) ?? 0)
        case .music: 1 + PresentationScore.allCases.count
        }
    }

    func pick(_ index: Int) -> Pick? {
        let scores = PresentationScore.allCases
        switch index {
        case 0: return .sound(.follow)
        case 1...scores.count: return .sound(.score(scores[index - 1]))
        case 1 + scores.count where options.music != nil: return options.musicMissing ? nil : .sound(.music)
        case rows.count - 1: return .chooseFile
        default: return nil
        }
    }

    /// 菜单打开时看一眼文件还在不在；接回移动硬盘后就能再点
    static let title = String(localized: "照片配声")
}

extension PresentationOptions {
    func readSound(_ settings: AppSettings) {
        self.settings = settings
        date = settings.presentationDate
        music = settings.presentationMusic.map { URL(fileURLWithPath: $0) }
        let stored = PresentationSound(stored: settings.presentationSound)
        sound = stored == .music && music == nil ? .follow : stored
    }

    func use(_ url: URL) {
        music = url
        musicMissing = false
        sound = .music
    }
}

extension BrowserModel {
    /// 现在用的自己的音乐；用自带配乐时没有
    var presentationMusic: URL? {
        presentationOptions.sound == .music ? presentationOptions.music : nil
    }

    var presentationSoundTitle: String {
        presentationMusic?.lastPathComponent ?? presentationScore.title
    }

    /// 换配声的唯一入口：试听中接着试听新的，放映中马上换。
    func choosePresentationSound(_ sound: PresentationSound) {
        let options = presentationOptions
        guard sound != options.sound else { return }
        let before = (presentationScore, presentationMusic)
        options.sound = sound
        if options.auditioning, before != (presentationScore, presentationMusic) { restartPresentationAudition() }
        if slideshow != nil { syncPresentationSound() }
    }

    /// 打开菜单时刷新。放映中文件被移走，也在这里换回自带配乐。
    func refreshPresentationMusic() {
        guard let url = presentationOptions.music else { return }
        Task {
            let missing = await MusicFile.missing(url)
            guard presentationOptions.music == url else { return }
            presentationOptions.musicMissing = missing
            if missing { presentationMusicFailed(url, missing: true) }
        }
    }

    /// 选文件窗口开着时放映停住。取消什么都不变，读不了时原来的选择不变。
    /// `returning`：从放映选项里点的。系统窗口一开选项面板就会收起，选完要回到原来的样子
    func choosePresentationMusic(returning: Bool = false) {
        guard !choosingMusic else { return }
        choosingMusic = true
        let options = presentationOptions
        let auditioning = options.auditioning
        let draft = (options.fromBeginning, options.effect), folder = folderURL, item = current?.url
        options.auditionTask?.cancel()
        setSlideshowHold(.music, true)
        let done: (URL?) -> Void = { [weak self] url in
            guard let self else { return }
            Task { @MainActor in
                if let url {
                    if await MusicFile.playable(url) {
                        options.use(url)
                    } else {
                        self.showMusicNotice(String(localized: "“\(MusicFile.shortName(url))”读不了，仍用“\(self.usedSoundName)”"))
                    }
                }
                self.choosingMusic = false
                self.setSlideshowHold(.music, false)
                if returning, self.slideshow == nil, self.movieRequest == nil, self.folderURL == folder, self.current?.url == item {
                    (options.fromBeginning, options.effect) = draft
                    options.reopened += 1
                }
                // 选项面板收起时试听已停、视频可能又放起来了，这时走“试听”按钮那条路，先停视频
                if auditioning { if options.auditioning { self.restartPresentationAudition() } else { self.togglePresentationAudition() } }
                if self.slideshow != nil { self.syncPresentationSound() }
            }
        }
        if let musicChooser { done(musicChooser()); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.message = String(localized: "选一首音乐，放映和导出短片都用它。")
        panel.prompt = String(localized: "music.choose.button", defaultValue: "选择", comment: "选音乐文件的窗口里的确认按钮")
        if let music = options.music, !options.musicMissing { panel.directoryURL = music.deletingLastPathComponent() }
        // 导出短片开着时它是一张表单，选文件窗口挂在它上面
        if let window = movieRequest != nil ? self.window?.attachedSheet ?? self.window : self.window {
            panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
        } else {
            done(panel.runModal() == .OK ? panel.url : nil)
        }
    }

    private var usedSoundName: String {
        if let music = presentationMusic { return MusicFile.shortName(music) }
        return movieRequest?.resolvedScore.title ?? presentationScore.title
    }

    /// 自己的音乐放不出来：换回“跟随特效”，提示一次，不中断。已经换回去的不再提示。
    func presentationMusicFailed(_ url: URL, missing: Bool) {
        let options = presentationOptions
        guard options.sound == .music, options.music == url else { return }
        options.musicMissing = missing
        options.sound = .follow
        let name = MusicFile.shortName(url), used = usedSoundName
        showMusicNotice(missing ? String(localized: "找不到“\(name)”，已换回“\(used)”")
                                : String(localized: "“\(name)”读不了，仍用“\(used)”"))
        if options.auditioning { restartPresentationAudition() }
        if slideshow != nil { syncPresentationSound() }
    }

    private func showMusicNotice(_ text: String) {
        if let movieRequest { movieRequest.showNotice(text); return }
        showToast(symbol: "exclamationmark.triangle", text: text, action: .chooseMusic, tone: .warning, solid: true, duration: 6)
    }
}
