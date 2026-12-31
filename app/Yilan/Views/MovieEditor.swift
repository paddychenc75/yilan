import SwiftUI
import UniformTypeIdentifiers

/// 与放映独立的系统表单，输入片名时键盘不会落到底下的网格或播放队列。
struct MovieEditor: View {
    let model: BrowserModel
    @Bindable var session: MovieSession
    let available: CGSize
    let reveal: () -> Void
    let close: () -> Void
    @FocusState private var editingName: Bool
    @State private var choosingScore = false
    private var compact: Bool { available.width < 950 || available.height < 600 }

    private var panelWidth: CGFloat {
        // 预览保持 16:9，短窗口还要给标题、控制条和操作区留出空间。
        let previewWidth = (available.height - 224) * 16 / 9
        let heightLimit = compact ? min((previewWidth + 44) / 0.61, previewWidth + 329) : previewWidth + 346
        return max(600, min(compact ? 890 : 1170, available.width - 36, heightLimit))
    }

    var body: some View {
        VStack(spacing: compact ? 10 : 16) {
            header
            if compact {
                HStack(spacing: 16) {
                    viewport
                    VStack(spacing: 10) {
                        title
                        transport
                        score
                    }
                    .frame(width: min(285, panelWidth * 0.39))
                }
                YilanDivider()
                fields
            } else {
                HStack(spacing: 24) {
                    VStack(spacing: 16) { viewport; transport }
                    VStack(spacing: 14) {
                        title
                        YilanDivider()
                        fields
                        YilanDivider()
                        score
                    }
                    .frame(width: 274)
                }
            }
            footer
        }
        .padding(compact ? 14 : 24)
        .frame(width: panelWidth)
        .foregroundStyle(.white)
        .background(Look.editorSurface)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        // 导出时控件都停用，焦点落在窗口上，onExitCommand 收不到 Esc。用“取消”快捷键，焦点在哪都能按（VX3）
        .background {
            Button("", action: back).keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0).opacity(0).focusable(false).accessibilityHidden(true)
        }
        .task(id: DateRequest(order: session.order, style: session.dateStyle)) { await session.updateOrder() }
        .onChange(of: session.interval) { session.seek(to: 0) }
        .onChange(of: session.effect) { refresh() }
        .onChange(of: session.options.sound) { refresh() }
        .onChange(of: session.options.music) { refresh() }
        .onChange(of: session.muted) { refresh() }
        .onChange(of: session.showCaption) { refresh() }
        .onChange(of: editingName) { if !editingName && session.showCaption { refresh() } }
        .onDisappear { session.pause() }
    }

    private struct DateRequest: Equatable {
        let order: MovieScope.Order
        let style: PhotoDateStyle
    }

    private func refresh() { session.seek(to: session.seconds, play: session.playing) }

    private func back() {
        if editingName { editingName = false; return }
        switch session.phase {
        case .writing, .stopping: session.cancelWriting()
        case .failed: session.backToEditing()
        case .saved, .editing: close()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("导出照片短片").font(.system(size: compact ? 15 : 17, weight: .semibold))
            YilanDivider(axis: .vertical)
            Label(session.effect.title, systemImage: session.effect.symbol).font(.system(size: YilanMetrics.smallLabelSize))
            Text(verbatim: session.photos.prefix(compact ? 1 : 3).map(\.item.name).joined(separator: " → "))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(YilanColor.textSecondary)
            Spacer(minLength: 0)
            Text(verbatim: Formatting.duration(session.duration)).monospacedDigit()
            YilanCloseButton(label: session.writing ? String(localized: "取消导出") : String(localized: "关闭")) {
                if session.writing { session.cancelWriting() } else { close() }
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                YilanTextField("照片短片", text: $session.name)
                    .font(.system(size: 16, weight: .semibold))
                    .focused($editingName)
                    .onSubmit { editingName = false }
                    .accessibilityLabel(Text("文件名"))
                YilanIconButton(symbol: "square.and.pencil", label: String(localized: "修改文件名"), diameter: 24, glyph: 13) { editingName = true }
            }
            Text(verbatim: session.summary)
                .font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary).lineLimit(2).minimumScaleFactor(0.85)
                .help(Text(verbatim: session.summary))
        }
        .disabled(session.phase != .editing)
    }

    private func choice<T: Hashable>(_ label: String, _ selection: Binding<T>, _ options: [T], unavailable: String? = nil,
                                     name: @escaping (T) -> String) -> some View {
        return HStack(spacing: 4) {
            Text(verbatim: label).foregroundStyle(YilanColor.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            YilanDropdown(label, options: options, selection: selection,
                          size: .large(width: compact ? min(132, panelWidth * 0.177) : 142), placeholder: unavailable, title: name)
        }
        .font(.system(size: compact ? 12 : 13))
    }

    private var fields: some View {
        LazyVGrid(columns: Array(repeating: SwiftUI.GridItem(.flexible(), spacing: 12), count: compact ? 3 : 1),
                  spacing: compact ? 7 : 12) {
            choice(String(localized: "放映效果"), $session.effect, ViewingEffect.menuOrder) { $0.title }
            choice(String(localized: "照片顺序"), $session.order, session.orders, name: session.orderName)
            choice(String(localized: "每张停留"), $session.interval, SlideshowSession.intervals) { String(localized: "\($0) 秒") }
            choice(String(localized: "清晰度"), $session.height, [720, 1080, 2160]) {
                switch $0 {
                case 2160: String(localized: "4K 超高清")
                case 1080: String(localized: "1080p 高清")
                default: "720p"
                }
            }
            choice(String(localized: "显示日期"), $session.dateStyle, PhotoDateStyle.allCases) { $0.title }
            choice(String(localized: "相纸题注"), $session.showCaption, [false, true],
                   unavailable: session.effect == .paper ? nil : String(localized: "仅限悬影")) {
                $0 ? String(localized: "显示片名") : String(localized: "不显示")
            }
            .help("悬影特效可将片名印在相纸上")
        }
        .disabled(session.phase != .editing)
    }

    private var scores: ScoreMenu { ScoreMenu(options: session.options, effect: session.effect) }

    private func chooseMusic() {
        session.hideNotice()
        session.pause()
        model.choosePresentationMusic()
    }

    private var score: some View {
        HStack(spacing: 8) {
            Button {
                if !choosingScore { model.refreshPresentationMusic() }
                choosingScore.toggle()
            } label: {
                HStack {
                    Image(systemName: "waveform").font(.title2).foregroundStyle(YilanColor.control)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: session.soundTitle).fontWeight(.medium).truncationMode(.middle)
                        Text(verbatim: session.soundDetail).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
                    }.lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .padding(.leading, 10).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(YilanItemStyle(inset: 0, radius: 12))
            .help(Text(verbatim: session.soundTitle))
            .accessibilityLabel(Text("照片配声"))
            .accessibilityValue(Text(verbatim: session.soundTitle + " " + session.soundDetail))
            .onKeyPress(.downArrow) { choosingScore = true; return .handled }
            YilanIconButton(symbol: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            label: session.muted ? String(localized: "取消静音") : String(localized: "静音"),
                            diameter: 28, glyph: 13) { session.muted.toggle() }
        }
        .padding(.trailing, 10).frame(height: compact ? 46 : 56)
        .background(choosingScore ? Look.fillPress : YilanColor.boxFill, in: RoundedRectangle(cornerRadius: 12))
        // 菜单比较高，开在这一行左边，不盖住它和上面的选项（VX2-09）
        .modifier(YilanDropdownAnchor(presented: $choosingScore, title: ScoreMenu.title, options: { scores.rows },
                                      selection: { scores.selected }, beside: true) { index in
            switch scores.pick(index) {
            case .sound(let sound): model.choosePresentationSound(sound)
            case .chooseFile: chooseMusic()
            case nil: break
            }
        })
        .disabled(session.phase != .editing)
    }

    private var viewport: some View {
        Color.black.aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image = session.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .blur(radius: session.phase == .editing ? 0 : 10)
                }
            }
            .overlay {
                switch session.phase {
                case .editing:
                    if session.loadingDates { YilanProgress("正在读取拍摄时间…") }
                    else if let notice = session.notice { Text(verbatim: notice).padding().background(.black.opacity(0.7)) }
                    else if session.image == nil { YilanProgress().accessibilityLabel(Text("正在读取照片…")) }
                default:
                    Color.black.opacity(0.45)
                    MovieExportCard(phase: session.phase, progress: session.progress, name: session.outputName, note: session.exportNote)
                }
            }
            .overlay(alignment: .top) {
                if let toast = session.toast {
                    ViewThatFits(in: .horizontal) {
                        notice(toast, lines: 1).fixedSize()
                        notice(toast, lines: 2)
                    }
                    .padding(12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func notice(_ text: String, lines: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.yellow)
            Text(verbatim: text).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            if session.phase == .editing { YilanToastAction(title: String(localized: "选择音乐"), action: chooseMusic) }
        }
        .font(.system(size: YilanToast.fontSize, weight: .medium))
        .foregroundStyle(YilanColor.textPrimary)
        .padding(.leading, YilanToast.inset)
        .padding(.trailing, session.phase == .editing ? (lines == 1 ? 4 : YilanToast.wrappedTrailing) : YilanToast.inset)
        .padding(.vertical, lines == 1 ? 0 : 8)
        .frame(minHeight: YilanToast.height)
        .modifier(YilanToastSurface(solid: true))
    }

    private var transport: some View {
        let button = Button {
            if session.playing { session.pause() } else { session.seek(to: session.seconds, play: true) }
        } label: {
            Image(systemName: session.playing ? "pause.fill" : "play.fill")
                .frame(width: 32, height: 32).contentShape(Circle())
        }.buttonStyle(YilanItemStyle(inset: 0, restingFill: Look.fillButton)).accessibilityLabel(session.playing ? String(localized: "暂停") : String(localized: "播放"))
        let strip = MovieTimeline(session: session)
        let time = Text(verbatim: Formatting.clock(session.seconds))
        let end = Text(verbatim: Formatting.duration(session.duration))
        return VStack(spacing: 7) {
            if compact {
                strip.frame(height: 26)
                HStack { time; Spacer(); button; Spacer(); end }
            } else {
                HStack(spacing: 12) { button; time; strip.frame(height: 36); end }
            }
        }
        .font(.system(size: YilanMetrics.smallLabelSize)).monospacedDigit().disabled(session.phase != .editing || session.loadingDates)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: session.outputName).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "MP4  ·  \(session.height * 16 / 9) × \(session.height)  ·  " +
                        (session.muted ? String(localized: "静音") : session.soundTitle))
                    .lineLimit(1).truncationMode(.middle)
                    .font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
            }
            Spacer()
            switch session.phase {
            case .writing, .stopping:
                Button("取消导出", action: session.cancelWriting).buttonStyle(YilanActionStyle(.secondary)).disabled(session.phase == .stopping)
            case .editing:
                Button(action: save) { YilanActionStyle.label("导出短片", symbol: "square.and.arrow.up") }
                    .disabled(session.loadingDates || session.photos.isEmpty)
            case .failed:
                Button("返回编辑", action: session.backToEditing).buttonStyle(YilanActionStyle(.secondary))
                Button("重试", action: save)
            case .saved:
                Button("在访达中显示", action: reveal).buttonStyle(YilanActionStyle(.secondary))
                Button("完成", action: close)
            }
        }
        .buttonStyle(YilanActionStyle(.primary))
    }

    private func save() {
        session.pause()
        editingName = false
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = session.fileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = String(localized: "请选择新的文件名，已有文件不会被覆盖。")
        guard let sheet = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: sheet) { response in
            guard response == .OK, let url = panel.url else { return }
            session.write(to: url)
        }
    }
}

/// 短片导出的四种情况，放在画面中间的小框里，按钮留在底部（VA5-84）
struct MovieExportCard: View {
    let phase: MovieSession.Phase
    let progress: Double
    let name: String
    /// 途中换了配乐、跳过了照片时代替文件名
    var note: String? = nil

    var body: some View {
        content
            .padding(16)
            .frame(width: 280)
            .modifier(YilanPopoverSurface())
            .padding(8)
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .editing: EmptyView()
        case .writing, .stopping:
            let title = phase == .writing ? String(localized: "正在导出短片…") : String(localized: "正在取消…")
            VStack(spacing: 8) {
                HStack {
                    Text(verbatim: title).yilanDialogTitle()
                    Spacer(minLength: 8)
                    Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit().yilanDialogMessage()
                }
                YilanProgressBar(value: progress)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        case .failed(let message):
            YilanDialogHead(.warning) {
                Text("导出失败").yilanDialogTitle()
                Text(verbatim: message).lineLimit(4).yilanDialogMessage().help(Text(verbatim: message))
            }
        case .saved:
            YilanDialogHead(.icon("checkmark.circle")) {
                Text("短片已导出").yilanDialogTitle()
                if let note { Text(verbatim: note).lineLimit(4).fixedSize(horizontal: false, vertical: true).yilanDialogMessage() }
                else { Text(verbatim: name).lineLimit(2).truncationMode(.middle).yilanDialogMessage().help(Text(verbatim: name)) }
            }
        }
    }
}

private struct MovieTimeline: View {
    let session: MovieSession
    var body: some View {
        GeometryReader { proxy in
            let photos = session.photos
            let count = min(photos.count, max(1, Int(proxy.size.width / 28)))
            let fraction = session.seconds / max(1, session.duration)
            HStack(spacing: 1) {
                ForEach(0..<count, id: \.self) { i in
                    let item = photos[i * (photos.count - 1) / max(1, count - 1)].item
                    MovieThumb(item: item)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .leading) {
                Capsule().fill(YilanColor.control).frame(width: 3)
                    .offset(x: max(0, proxy.size.width - 3) * fraction)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { action in
                session.seek(to: session.duration * action.location.x / max(proxy.size.width, 1))
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("播放进度"))
            .accessibilityValue(Text(verbatim: Formatting.clock(session.seconds)))
            .accessibilityAdjustableAction { direction in
                session.seek(to: session.seconds + (direction == .increment ? 1 : -1))
            }
        }
    }
}

private struct MovieThumb: View {
    let item: MediaItem
    @State private var image: CGImage?

    var body: some View {
        Color.white.opacity(0.08).overlay {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }
        .clipped()
        .task(id: item) {
            image = ThumbnailStore.shared.cached(item)?.image
            if image == nil {
                let thumb = await ThumbnailStore.shared.thumbnail(for: item)
                if !Task.isCancelled { image = thumb?.image }
            }
        }
    }
}
