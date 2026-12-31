import AVFoundation
import AppKit
import SwiftUI

/// 每块放映工具只有一个弹层。切换入口时沿用暂停，旧菜单的延迟关闭不能影响新菜单。
@MainActor @Observable
final class PresentationMenu {
    struct Opening: Equatable {
        let id = UUID()
        let kind: PresentationChoice.Kind
        let source: URL?
        let folder: URL?
        let playing: Bool
        let generation: Int
    }

    private(set) var current: Opening?

    func toggle(_ kind: PresentationChoice.Kind, model: BrowserModel) {
        let generation = model.slideshowRuntime.observeGeneration
        // 快速退出又从同一张开播时，旧视图可能尚未消失。新会话第一次点击仍应打开菜单。
        if current?.generation != generation { current = nil }
        if let current, current.kind == kind {
            dismiss(current, model: model)
            return
        }
        let playing = model.slideshow != nil
        if current == nil && playing {
            model.setFloatingBarHold(.menu, true)
            model.setSlideshowHold(.intervalMenu, true)
        }
        current = Opening(kind: kind, source: model.current?.url, folder: model.folderURL,
                          playing: playing, generation: generation)
    }

    /// 只允许仍与本次媒体和放映状态相符的回调提交一次。
    @discardableResult
    func dismiss(_ opening: Opening, model: BrowserModel, commit: (() -> Void)? = nil) -> Bool {
        guard current == opening else { return false }
        current = nil
        guard opening.generation == model.slideshowRuntime.observeGeneration else { return false }
        let valid = opening.source == model.current?.url && opening.folder == model.folderURL
            && opening.playing == (model.slideshow != nil)
        if valid { commit?() }
        if opening.playing, opening.generation == model.slideshowRuntime.observeGeneration {
            if model.slideshow?.holds.contains(.menu) != true { model.setFloatingBarHold(.menu, false) }
            model.setSlideshowHold(.intervalMenu, false)
        }
        return valid
    }
}

/// 启动前和放映中共用的单选菜单。选择值与键盘高亮分开，取消不写回。
struct PresentationChoice: View {
    let model: BrowserModel
    let kind: Kind
    var compact = false
    var above = false
    var narrow = false

    enum Kind { case effect, order, interval, score }

    private var choices: [YilanOption] {
        switch kind {
        case .effect: ViewingEffect.menuOrder.map { YilanOption(title: $0.title) }
        case .order: PresentationOrder.allCases.map { YilanOption(title: $0.title) }
        case .interval: SlideshowSession.intervals.map { YilanOption(title: String(localized: "slideshow.interval.seconds \($0)")) }
        case .score: scores.rows
        }
    }

    private var effect: ViewingEffect { model.presentationOptions.effect ?? model.viewingEffect }
    private var scores: ScoreMenu { ScoreMenu(options: model.presentationOptions, effect: effect) }
    private var selected: Int {
        switch kind {
        case .effect: ViewingEffect.menuOrder.firstIndex(of: effect) ?? 0
        case .order: model.presentationOrder.rawValue
        case .interval: SlideshowSession.intervals.firstIndex(of: model.settings.slideshowInterval) ?? 1
        case .score: scores.selected
        }
    }
    private var title: String {
        switch kind {
        case .effect: String(localized: "放映效果")
        case .order: String(localized: "播放顺序")
        case .interval: String(localized: "每张停留")
        case .score: String(localized: "照片配声")
        }
    }
    private var icon: String {
        switch kind {
        case .effect: above && effect == .projector ? "videoprojector" : effect.symbol
        case .order: model.presentationOrder.shuffled ? "shuffle" : model.presentationOrder.loop ? "repeat" : "list.number"
        case .interval: "timer"
        case .score: "waveform"
        }
    }

    var menu = PresentationMenu()
    private var opening: PresentationMenu.Opening? { menu.current?.kind == kind ? menu.current : nil }
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    /// 启动前只写本次放映的草稿，放映中直接更新当前画面。
    func apply(_ index: Int) {
        // 再次点中带勾的那行只收起菜单，不要中断试听或重置本张的计时。
        guard choices.indices.contains(index), index != selected else { return }
        // 菜单开着时最后一张照片也可能被移走，迟到的选择不能改动纯视频队列。
        if model.slideshow?.hasPhotos == false, kind == .score || kind == .interval { return }
        let options = model.presentationOptions
        let previousScore = (model.presentationScore, model.presentationMusic)
        switch kind {
        case .effect:
            let effect = ViewingEffect.menuOrder[index]
            if model.slideshow != nil { model.chooseViewingEffect(effect) } else { options.effect = effect }
        case .order: model.choosePresentationOrder(PresentationOrder.allCases[index])
        case .interval: model.setSlideshowInterval(SlideshowSession.intervals[index])
        case .score:
            switch scores.pick(index) {
            case .sound(let sound): model.choosePresentationSound(sound)
            case .chooseFile: model.choosePresentationMusic(returning: model.slideshow == nil)
            case nil: break
            }
            return
        }
        if options.auditioning, previousScore != (model.presentationScore, model.presentationMusic) {
            model.restartPresentationAudition()
        }
        if model.slideshow != nil { model.syncPresentationSound() }
    }

    private var value: String {
        switch kind {
        case .interval: String(localized: "\(model.settings.slideshowInterval) 秒")
        case .score: !above && model.presentationOptions.sound == .follow
            ? String(localized: "跟随特效") + " · " + model.presentationScore.title
            : model.presentationSoundTitle
        default: choices[selected].title
        }
    }

    /// 展开的底片位于按钮上方，菜单锚点抬到它的上方；按钮和视频进度条均不位移。
    private var attachment: PopoverAttachmentAnchor {
        guard above, model.slideshow?.stripVisible == true else { return .rect(.bounds) }
        let gap = (SlideshowBar.height - YilanMetrics.playbackHeight) / 2 + StageLayout.presentationStripGap + StripMetrics.presentation.railHeight
        return .point(UnitPoint(x: 0.5, y: -gap / YilanMetrics.playbackHeight))
    }

    var body: some View {
        let presented = opening
        // 消失和重排回调只关本次绘制对应的菜单，避免迟到时关掉同种类的新弹层。
        let dismiss: () -> Void = {
            if let presented { menu.dismiss(presented, model: model) }
        }
        let shown = Binding(get: { presented != nil && menu.current == presented }, set: { visible in
            if !visible { dismiss() }
        })
        Button {
            if kind == .score { model.refreshPresentationMusic() }
            menu.toggle(kind, model: model)
        } label: {
            HStack(spacing: narrow ? 4 : 6) {
                if above {
                    PlaybackSymbol(name: icon)
                } else if compact || kind == .score || kind == .effect {
                    Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 16)
                }
                if !compact {
                    let file = kind == .score && model.presentationMusic != nil
                    Text(verbatim: value).lineLimit(1).truncationMode(file ? .middle : .tail).minimumScaleFactor(file ? 1 : 0.85).monospacedDigit()
                        .modifier(MusicNameWidth(limit: file ? (above ? 110 : 190) : nil))
                }
                if !(above && narrow && compact) {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium)).frame(width: 12).opacity(0.75)
                        .rotationEffect(.degrees((above != (presented != nil)) ? 180 : 0))
                }
            }
            .font(.system(size: narrow ? YilanMetrics.smallLabelSize : YilanMetrics.labelSize, weight: .medium))
            // 放映条压在照片上，打开时用纯白；选项面板是深色底，照旧青绿（设计师 2026-12-31）
            .foregroundStyle(presented == nil ? Look.paper : above ? .white : Look.jade)
            .padding(.horizontal, narrow ? (compact ? 2 : 5) : 9)
            .frame(minWidth: above && narrow && compact ? 32 : kind == .interval && !narrow ? 62 : 36,
                   minHeight: above ? YilanMetrics.playbackHeight : YilanMetrics.row)
            .contentShape(Capsule())
        }
        .buttonStyle(YilanItemStyle(selected: presented != nil, inset: above ? 2 : 0,
                                    restingFill: above ? .clear : Look.panelCloseFill))
        .focused($focused)
        .help(title + " · " + value)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: value))
        .onChange(of: enabled) { if !enabled { dismiss() } }
        .onChange(of: model.current?.url) { dismiss() }
        .onChange(of: model.folderURL) { dismiss() }
        .onChange(of: model.slideshow != nil) { dismiss() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { old, new in
            if old != new { dismiss() }
        }
        .onDisappear { dismiss() }
        .popover(isPresented: shown, attachmentAnchor: attachment, arrowEdge: above ? .bottom : .top) {
            if let opening = presented {
                PresentationChoices(title: title, options: choices, selection: selected, above: above,
                                    available: (model.window?.contentView?.bounds.height ?? 600) - 96) { index in
                    if menu.dismiss(opening, model: model, commit: { apply(index) }) { focused = true }
                } cancel: {
                    if menu.dismiss(opening, model: model) { focused = true }
                }
                .id(opening.id)
                .modifier(YilanPopoverBackdrop())
            }
        }
    }
}

/// 文件名不超过这个宽度，短名字按自己的宽度
private struct MusicNameWidth: ViewModifier {
    let limit: CGFloat?
    func body(content: Content) -> some View {
        if let limit {
            ViewThatFits(in: .horizontal) {
                content.fixedSize()
                content
            }
            .frame(maxWidth: limit).fixedSize(horizontal: true, vertical: false)
        } else { content }
    }
}

/// 放映条和放映选项里点开的单选列表。装在系统弹层里，键盘焦点在列表自己身上。
struct PresentationChoices: View {
    let title: String
    let options: [YilanOption]
    let selection: Int
    let above: Bool
    /// 窗口矮时列表收短，上面滚动、固定的几项一直看得见
    var available: CGFloat = .infinity
    let commit: (Int) -> Void
    let cancel: () -> Void
    @State private var cursor = YilanOptionCursor()
    @FocusState private var focused: Bool
    @ViewerReduceMotion private var reduced
    @State private var visible = false

    var body: some View {
        let detail = options.contains { $0.detail != nil }
        YilanOptionList(title: title, options: options, selection: selection, cursor: $cursor, commit: commit)
            .frame(width: YilanOptionLayout.width(options, minimum: detail ? YilanOptionLayout.detailedWidth : 164),
                   height: min(YilanOptionLayout.height(options, title: title), max(160, available)))
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.upArrow) { move(.up) }
            .onKeyPress(.downArrow) { move(.down) }
            .onKeyPress(.home) { move(.first) }
            .onKeyPress(.end) { move(.last) }
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                if let index = cursor.highlighted(selection: selection), options[index].enabled { commit(index) }
                return .handled
            }
            .onKeyPress(.escape) { cancel(); return .handled }
            .onKeyPress(.tab) { cancel(); return .ignored }
            .offset(y: visible || reduced ? 0 : (above ? 3 : -3))
            .opacity(visible || reduced ? 1 : 0)
            .onAppear {
                focused = true
                withAnimation(reduced ? nil : .easeOut(duration: 0.12)) { visible = true }
            }
    }

    private func move(_ step: YilanOptionCursor.Step) -> KeyPress.Result {
        cursor.move(step, options: options, selection: selection)
        return .handled
    }
}

struct SlideshowOptionsView: View {
    let model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var durations: [URL: Double] = [:]
    @State private var contentHeight: CGFloat = 0
    @State private var menu = PresentationMenu()

    /// 留出顶栏、弹层箭头和下沿。短面板按内容收起，混合放映的第二个启动按钮可滚动到达。
    static func panelHeight(content: CGFloat, window: CGFloat) -> CGFloat {
        let available = max(1, window - 80)
        return min(content > 0 ? content : 396, available)
    }

    var body: some View {
        let plan = model.presentationPlan()
        let photoCount = plan.photoCount
        let hasPhotos = photoCount > 0
        let options = model.presentationOptions
        let videos = plan.list.filter { $0.kind == .video }
        let windowHeight = model.window?.contentView?.bounds.height ?? 440
        let compact = windowHeight < 500
        let panel = VStack(alignment: .leading, spacing: compact ? 5 : 10) {
            HStack {
                Text(plan.picked ? String(localized: "已选项目") : model.canClearFilter ? String(localized: "筛选结果") : String(localized: "当前文件夹"))
                    .yilanPopoverTitle()
                Spacer()
                if !plan.list.isEmpty { PresentationChoice(model: model, kind: .effect, menu: menu) }
            }
            Text(verbatim: summary(plan)).font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary)
            if !plan.list.isEmpty {
                HStack(spacing: 6) {
                    ForEach(plan.previews) { item in
                        StackThumbnail(item: item)
                            .overlay(alignment: .bottomTrailing) {
                                if item.kind == .video {
                                    Badge {
                                        HStack(spacing: 2) {
                                            Image(systemName: "play.fill").font(.system(size: 8))
                                            if let time = durations[item.url] { Text(verbatim: Formatting.duration(time)) }
                                        }
                                    }.padding(3)
                                }
                            }
                    }
                }
                .padding(.vertical, compact ? 0 : 4)
            }
            if !model.isGrid && !plan.picked, let index = model.currentIndex, index > 0 {
                HStack {
                    Text("本次起点")
                    Spacer()
                    YilanSegments(String(localized: "本次起点"), options: [false, true],
                                  selection: Binding(get: { options.fromBeginning }, set: { options.fromBeginning = $0 }),
                                  minimumHeight: 0) {
                        $0 ? String(localized: "从头开始") : String(localized: "从第 \(index + 1) 项起")
                    }.fillingRow().frame(width: 236)
                }
            }
            if hasPhotos {
                HStack {
                    Text("每张停留")
                    Spacer()
                    YilanSegments(String(localized: "每张停留"), options: SlideshowSession.intervals,
                                  selection: Binding(get: { model.settings.slideshowInterval },
                                                     set: { model.setSlideshowInterval($0) }), minimumHeight: 0) {
                        String(localized: "slideshow.interval.short \($0)", comment: "放映选项“每张停留”四段：英文用短写，整词放不下")
                    }.fillingRow().frame(width: 236)
                }
                HStack {
                    Text("显示日期")
                    Spacer()
                    YilanSegments(String(localized: "显示日期"), options: PhotoDateStyle.allCases,
                                  selection: Binding(get: { options.date }, set: { options.date = $0 }), minimumHeight: 0) { $0.title }
                        .fillingRow().frame(width: 236)
                }
                HStack {
                    PresentationChoice(model: model, kind: .score, menu: menu)
                    Spacer()
                    Button { model.togglePresentationAudition() } label: {
                        Label(options.auditioning ? String(localized: "停止试听") : String(localized: "试听"),
                              systemImage: options.auditioning ? "stop.fill" : "play.fill")
                            .padding(.horizontal, 9).frame(height: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(YilanItemStyle(selected: options.auditioning, inset: 0))
                    .disabled(model.video.isMuted || model.video.volume == 0)
                }
            }
            HStack {
                PresentationChoice(model: model, kind: .order, menu: menu)
                Spacer()
                Button {
                    options.endAudition()
                    model.video.toggleMute()
                } label: {
                    Label(model.video.isMuted ? String(localized: "静音") : String(localized: "有声"),
                          systemImage: model.video.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .padding(.horizontal, 9).frame(height: 32)
                        .contentShape(Capsule())
                }
                .buttonStyle(YilanItemStyle(selected: model.video.isMuted, inset: 0))
            }
            startButton(onlyPhotos: false, count: plan.list.count,
                        duration: plan.duration(interval: model.settings.slideshowInterval, videoDurations: durations))
            if !videos.isEmpty && hasPhotos {
                startButton(onlyPhotos: true, count: photoCount,
                            duration: Double(photoCount * model.settings.slideshowInterval))
            }
        }
        .font(.system(size: YilanMetrics.labelSize, weight: .medium))
        .padding(.horizontal, 16)
        .padding(.vertical, compact ? 10 : 16)
        YilanScrollView {
            panel.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(width: 396, height: Self.panelHeight(content: contentHeight, window: windowHeight))
        .modifier(YilanPopoverBackdrop())
        .task(id: videos) {
            var times = [URL: Double]()
            for item in videos {
                guard !Task.isCancelled else { return }
                if let cached = ThumbnailStore.shared.cached(item)?.duration { times[item.url] = cached }
                else if let seconds = try? await AVURLAsset(url: item.url).load(.duration).seconds, seconds.isFinite {
                    times[item.url] = seconds
                }
            }
            if !Task.isCancelled { durations = times }
        }
        .onDisappear { options.endDraft() }
        .onChange(of: model.folderURL) { options.endDraft(resume: false) }
        .onChange(of: model.current?.url) { options.endDraft(resume: false) }
        .onChange(of: model.video.isMuted) { if model.video.isMuted { options.endAudition() } }
        .onChange(of: model.video.isPlaying) { if model.video.isPlaying { options.endAudition(resume: false) } }
        .onChange(of: model.slideshow != nil) { if model.slideshow != nil { dismiss() } }
    }

    private func summary(_ plan: PresentationPlan) -> String {
        var parts: [String] = []
        if plan.photoCount > 0 { parts.append(String(localized: "\(plan.photoCount) 张照片")) }
        if plan.videoCount > 0 { parts.append(String(localized: "\(plan.videoCount) 段视频")) }
        if parts.isEmpty { parts.append(String(localized: "请选择照片或视频")) }
        if plan.skipped > 0 {
            let picks = model.presentationSelection ?? []
            let folders = model.subfolders.count { picks.contains($0.url) }
            let failed = model.failureItem.map { !plan.picked || picks.contains($0.url) } == true ? 1 : 0
            let hidden = max(0, plan.skipped - folders - failed)
            if folders > 0 { parts.append(String(localized: "跳过 \(folders) 个文件夹")) }
            if failed > 0 { parts.append(String(localized: "有 1 项无法打开")) }
            if hidden > 0 { parts.append(String(localized: "已筛除 \(hidden) 项")) }
        }
        return parts.joined(separator: " · ")
    }

    private func startButton(onlyPhotos: Bool, count: Int, duration: Double?) -> some View {
        Button {
            model.startPresentation(photosOnly: onlyPhotos)
            dismiss()
        } label: {
            HStack {
                Image(systemName: onlyPhotos ? "photo" : "play.fill")
                Text(onlyPhotos ? String(localized: "只放照片 · \(count) 张") : String(localized: "开始放映 · \(count) 项"))
                Spacer()
                Text(verbatim: duration.map { Formatting.duration($0) } ?? "—").monospacedDigit()
            }
        }
        .buttonStyle(YilanActionStyle(onlyPhotos ? .secondary : .primary, height: 36,
                                      horizontalPadding: 14, expand: true))
        .keyboardShortcut(onlyPhotos ? nil : model.keymapStore.keymap.keyboardShortcut(for: .slideshow))
        .disabled(count == 0 || !model.canStartPresentation)
    }
}
