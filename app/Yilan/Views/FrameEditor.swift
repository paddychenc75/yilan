import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// 取色框的自动色可来自任意照片。用线性亮度比较黑、白勾选符的对比度。
enum FrameSwatch {
    static func darkCheckmark(_ rgb: Int) -> Bool {
        func linear(_ byte: Int) -> Double {
            let x = Double(byte & 255) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let light = 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        return (light + 0.05) / 0.05 >= 1.05 / (light + 0.05)
    }
}

/// 只允许沿放大后超出取景区的轴拖动。按可移动距离保存位置，缩放窗口后仍能对照同一条边。
struct FrameInspection {
    private(set) var magnified = false
    private var position = CGSize.zero
    var scale: CGFloat { magnified ? 2 : 1 }

    mutating func toggle() {
        magnified.toggle()
        position = .zero
    }

    private func travel(image: CGSize, viewport: CGSize) -> CGSize {
        guard magnified, image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return .zero }
        let factor = min(viewport.width / image.width, viewport.height / image.height) * scale
        return CGSize(width: max(0, (image.width * factor - viewport.width) / 2),
                      height: max(0, (image.height * factor - viewport.height) / 2))
    }

    func offset(image: CGSize, viewport: CGSize, drag: CGSize = .zero) -> CGSize {
        let limit = travel(image: image, viewport: viewport)
        return CGSize(width: min(limit.width, max(-limit.width, position.width * limit.width + drag.width)),
                      height: min(limit.height, max(-limit.height, position.height * limit.height + drag.height)))
    }

    mutating func pan(image: CGSize, viewport: CGSize, drag: CGSize) {
        let limit = travel(image: image, viewport: viewport)
        let end = offset(image: image, viewport: viewport, drag: drag)
        position = CGSize(width: limit.width > 0 ? end.width / limit.width : 0,
                          height: limit.height > 0 ? end.height / limit.height : 0)
    }
}

struct FrameEditor: View {
    let model: BrowserModel
    let request: FrameSessionRequest
    @Bindable var session: FrameSession
    private var items: [MediaItem] { request.items }

    init(model: BrowserModel, request: FrameSessionRequest) {
        self.model = model
        self.request = request
        self.session = request.session
    }

    @ViewerReduceMotion private var reduceMotion
    @State private var signing = false
    @GestureState private var holdingOriginal = false
    @GestureState private var drag = CGSize.zero
    @State private var inspection = FrameInspection()

    private struct PreviewKey: Equatable {
        let source: URL
        let design: FrameDesign
    }
    @State private var decodedSource: URL?
    @State private var rendered: PreviewKey?
    @State private var preview: DecodedImage?
    @State private var decoded: DecodedImage?
    @State private var issue: String?
    @State private var metadata = false
    @FocusState private var signatureFocused: Bool

    var body: some View {
        ZStack {
            Color(white: 0.095)
            if let source = session.current {
                Color(cgColor: FrameComposition.color(source.sample)).opacity(0.38)
                LinearGradient(colors: [.black.opacity(0.18), .clear, .black.opacity(0.64)], startPoint: .top, endPoint: .bottom)
                let key = PreviewKey(source: source.id, design: session.design)
                workspace(source)
                    .disabled(covered)
                    .accessibilityHidden(covered)
                    .blur(radius: session.step == .editing ? 0 : 9)
                    .onChange(of: source.id) { inspection = FrameInspection() }
                    .task(id: key) { await show(source, key: key) }
            }
            if session.step != .editing {
                YilanDim()
                // 上面又盖了一个框时，下面这个不再响应回车和点按
                overlayContent
                    .disabled(asking)
                    .accessibilityHidden(asking)
            }
            if let exit = request.pendingExit { discardDialog(exit) }
            else if let notice = session.notice { noticeDialog(notice) }
        }
        .preferredColorScheme(.dark)
        .buttonStyle(.plain)
        .onAppear {
            if session.selected.isEmpty { session.start(items, skippedFolders: request.skippedFolders, viewer: model) }
        }
        .onDisappear { session.stop() }
    }

    /// 编辑界面被框挡住，不响应鼠标、键盘和读屏
    private var covered: Bool { session.step != .editing || asking }
    /// “放弃未导出的更改？”或出错提示正开着
    private var asking: Bool { request.pendingExit != nil || session.notice != nil }

    private func discardDialog(_ exit: FrameSessionRequest.Exit) -> some View {
        YilanDialog {
            YilanDialogHead(.warning, titleOnly: true) { Text("放弃未导出的更改？").yilanDialogTitle() }
            YilanDialogActions {
                Button("继续编辑") { request.pendingExit = nil }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("放弃更改") {
                    request.pendingExit = nil
                    model.finishFrame(request, exit: exit)
                }
                .buttonStyle(YilanActionStyle.confirmation(.destructive))
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func noticeDialog(_ notice: String) -> some View {
        YilanDialog(escape: { session.notice = nil }) {
            YilanDialogHead(.warning) {
                Text("相框").yilanDialogTitle()
                Text(verbatim: notice).yilanDialogMessage()
            }
            YilanDialogActions {
                Button("好") { session.notice = nil }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func back() {
        model.frameBack()
    }

    /// 解码与调参共用一次任务。切换素材后，即使旧素材的调参防抖刚结束也不能写回。
    private func show(_ source: FrameSource, key: PreviewKey) async {
        guard !Task.isCancelled, key.source == session.current?.id, key.design == session.design else { return }
        do {
            let photo: DecodedImage
            if decodedSource == source.id, let decoded {
                photo = decoded
                // 换款式、换颜色立即出图。拖旋钮、打字会连着变，稍等一下再合成
                if let shown = rendered?.design, shown.isContinuousChange(to: key.design) {
                    try await Task.sleep(for: .milliseconds(55))
                }
            } else {
                decodedSource = source.id
                decoded = nil
                rendered = nil
                preview = nil
                issue = nil
                photo = try await source.decode(limit: 2400)
                try Task.checkCancellation()
                decoded = photo
            }
            let image = try await source.compose(photo, design: key.design, limit: 2600)
            guard !Task.isCancelled, key.design == session.design, key.source == session.current?.id else { return }
            preview = image
            issue = nil
            rendered = key
        } catch {
            if !Task.isCancelled && key.design == session.design && key.source == session.current?.id {
                issue = FrameSource.error(error)
                preview = nil
                rendered = key
            }
        }
    }

    private var proofReady: Bool {
        guard let source = session.current else { return false }
        return rendered == PreviewKey(source: source.id, design: session.design)
    }

    private func workspace(_ source: FrameSource) -> some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 820
            VStack(spacing: 12) {
                header(source, compact: compact)
                    .padding(.leading, model.sidebarPresentation.docked ? 0 : 132 - (compact ? 10 : 22))
                HStack(spacing: compact ? 6 : 12) {
                    ViewThatFits(in: .vertical) {
                        leftTools(source, compact: compact)
                        YilanScrollView(edge: compact ? 5 : 9) { leftTools(source, compact: compact) }
                    }.frame(width: compact ? 84 : 122)
                    stage
                    YilanScrollView {
                        rightTools.frame(minHeight: max(0,proxy.size.height-285))
                    }.scrollIndicators(.hidden).frame(width: compact ? 120 : 154)
                }
                if signing {
                    signatureEditor
                } else {
                    FrameShelf(source: source, design: $session.design)
                }
            }
            .padding(.horizontal, compact ? 10 : 22)
            .padding(.vertical, 16)
        }
    }

    private func header(_ source: FrameSource, compact: Bool) -> some View {
        let plan = FrameComposition(size: source.size, design: session.design)
        let origin = session.sourceDescription(source) ?? String(localized: "编辑副本")
        let dimensions = "\(Int(plan.canvas.width)) × \(Int(plan.canvas.height))"
        let detail = [origin, dimensions, FrameDesign.names[session.design.style]].joined(separator: "  ·  ")
        return HStack(spacing: compact ? 6 : 12) {
            YilanBackButton(action: back)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: detail).fixedSize()
                    Text(verbatim: origin + "  ·  " + dimensions).fixedSize()
                    Text(verbatim: origin).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption).foregroundStyle(YilanColor.textSecondary)
                .accessibilityLabel(Text(verbatim: detail))
            }.frame(maxWidth: .infinity, alignment: .leading)
                .help(Text(verbatim: source.name + "\n" + detail))
            HStack(spacing: 1) {
                tab(false, label: String(localized: "相框"), icon: "photo", compact: compact)
                tab(true, label: String(localized: "署名"), icon: "signature", compact: compact)
            }
            .padding(4).background(.black.opacity(0.25), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.33)) }
            Button { session.checkBatch() } label: {
                YilanActionStyle.label("导出", symbol: "square.and.arrow.up")
            }.buttonStyle(YilanActionStyle(.primary, minWidth: 0, horizontalPadding: 14, fontSize: 12))
                .disabled(session.importing).frame(maxWidth: compact ? 116 : .infinity, alignment: .trailing)
        }
    }

    private func tab(_ value: Bool, label: String, icon: String, compact: Bool) -> some View {
        Button { signing = value } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                if !compact { Text(verbatim: label) }
            }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .help(label)
                .padding(.horizontal, compact ? 12 : 16).frame(height: 32)
                .contentShape(Capsule())
                .foregroundStyle(signing == value ? YilanColor.selectionLabel : .secondary)
        }
        .buttonStyle(YilanItemStyle(selected: signing == value, inset: 0))
        .accessibilityAddTraits(signing == value ? .isSelected : [])
    }

    private var stage: some View {
        GeometryReader { proxy in
            let photo = decodedSource == session.current?.id ? (holdingOriginal ? decoded : preview) : nil
            let size = photo?.pixelSize ?? .zero
            ZStack {
                if let photo {
                    Image(decorative: photo.image, scale: 1).resizable().scaledToFit()
                        .id(rendered?.design.style)
                        .transition(.opacity)
                        .scaleEffect(inspection.scale)
                        .offset(inspection.offset(image: size, viewport: proxy.size, drag: drag))
                        .shadow(color: .black.opacity(0.75), radius: 12, y: 9)
                } else if proofReady, let issue {
                    YilanInlineNote(issue, tone: .error)
                } else { YilanProgress().accessibilityLabel(Text("正在读取照片…")) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? nil : .easeOut(duration: YilanMetrics.feedbackDuration),
                       value: rendered?.design.style)
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { value, state, _ in
                state = value.translation
            }.onEnded { value in
                inspection.pan(image: size, viewport: proxy.size, drag: value.translation)
            })
            .onTapGesture(count: 2) { inspection.toggle() }
        }.clipped()
    }

    private func leftTools(_ source: FrameSource, compact: Bool) -> some View {
        VStack(spacing: 14) {
            Button { inspection.toggle() } label: {
                VStack {
                    Image(decorative: source.thumbnail.image, scale: 1).resizable().scaledToFill()
                        .scaleEffect(2).frame(width: compact ? 50 : 75, height: compact ? 50 : 75)
                        .clipShape(Circle()).overlay { Circle().strokeBorder(.white.opacity(0.42), lineWidth: 3) }
                        .shadow(color: .black, radius: 5, y: 4)
                    Label(inspection.magnified ? String(localized: "还原") : String(localized: "放大"), systemImage: "magnifyingglass")
                }
                // 圆图和文字之间的空隙也能点
                .contentShape(Rectangle())
            }
            Label("原图", systemImage: "rectangle.split.2x1")
                .padding(.horizontal, 10).frame(height: 30)
                .background(.white.opacity(holdingOriginal ? 0.25 : 0.065), in: Capsule())
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).updating($holdingOriginal) { _, held, _ in held = true })
                .help("按住查看原图")
            if session.selected.count > 1 {
                navigation
                // 和“放大”“原图”同一种小号白字，能点的高度 28（VA5-100）
                Button { session.remove(source) } label: {
                    Label("移出", systemImage: "minus")
                        .padding(.horizontal, 10).frame(height: YilanMetrics.smallHit)
                        .contentShape(Capsule())
                }
            }
            if session.skippedCount > 0 { Text("跳过 \(session.skippedCount) 项").foregroundStyle(YilanColor.textSecondary) }
        }.font(.caption)
    }

    private var navigation: some View {
        let count = Text(verbatim: "\(session.index+1) / \(session.sources.count)").monospacedDigit().lineLimit(1).fixedSize()
        // 窄窗这一列只有 84，两位数以上放不下时数字单独一行，箭头不缩小
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { turn(-1); count; turn(1) }
            VStack(spacing: 0) { count; HStack(spacing: 4) { turn(-1); turn(1) } }
        }
    }

    /// 能点的范围 28 × 28（VA5-100）
    private func turn(_ step: Int) -> some View {
        YilanIconButton(symbol: step < 0 ? "chevron.left" : "chevron.right",
                        label: step < 0 ? String(localized: "上一张") : String(localized: "下一张"),
                        diameter: YilanMetrics.smallHit, glyph: 11) { session.index += step }
            .disabled(!session.sources.indices.contains(session.index + step))
    }

    private var rightTools: some View {
        VStack(spacing: 19) {
            if signing {
                YilanDial(String(localized: "大小"), value: $session.design.signature.size, in: 40...150)
                HStack(spacing: 5) {
                    Text("不透明度")
                    Text(verbatim: "\(Int(session.design.signature.opacity.rounded()))%").monospacedDigit()
                }.foregroundStyle(YilanColor.textSecondary).accessibilityHidden(true)
                YilanSlider("不透明度", value: $session.design.signature.opacity, in: 10...100)
                    .accessibilityValue(Text(verbatim: "\(Int(session.design.signature.opacity.rounded()))%"))
                YilanSegments(String(localized: "对齐"), options: [0, 1, 2],
                              selection: $session.design.signature.alignment, minimumHeight: 0,
                              symbol: { ["text.alignleft", "text.aligncenter", "text.alignright"][$0] }) {
                    [String(localized: "左对齐"), String(localized: "居中对齐"), String(localized: "右对齐")][$0]
                }
                if session.design.signature.png == nil {
                    YilanSegments(String(localized: "深浅"), options: [0, 1, 2],
                                  selection: $session.design.signature.tone, minimumHeight: 0) {
                        [String(localized: "自动"), String(localized: "浅"), String(localized: "深")][$0]
                    }
                }
            } else {
                YilanDial(String(localized: "边宽"), value: $session.design.edge, in: 40...200)
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { i in
                        let rgb = i == 0 ? session.design.styleColor(sample: session.current?.sample ?? 0) : FrameDesign.colors[i]
                        let chosen = session.design.tint == i
                        Button { session.design.tint = i } label: {
                            Circle().fill(Color(cgColor: FrameComposition.color(rgb)))
                                .frame(width: 18, height: 18)
                                .overlay { Circle().stroke(.white.opacity(0.38)) }
                                .overlay {
                                    if chosen {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(FrameSwatch.darkCheckmark(rgb) ? Color.black : Color.white)
                                    }
                                }
                                .padding(2).overlay { Circle().stroke(YilanColor.selectionRing.opacity(chosen ? 1 : 0)) }
                        }
                        .accessibilityLabel(Text(verbatim: FrameDesign.tints[i]))
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .help(FrameDesign.tints[i])
                    }
                }
                Text(FrameDesign.tints[session.design.tint]).foregroundStyle(YilanColor.textSecondary)
                // 换款只改变操作是否可见，不让正在调整的旋钮和色盘上下跳。
                Button { metadata.toggle() } label: {
                    YilanActionStyle.label("拍摄参数", symbol: "slider.horizontal.3")
                }
                .buttonStyle(YilanActionStyle(.secondary, minWidth: 0, fontSize: YilanMetrics.smallLabelSize, expand: true))
                .opacity(session.design.style >= 12 ? 1 : 0)
                .disabled(session.design.style < 12)
                .allowsHitTesting(session.design.style >= 12)
                .accessibilityHidden(session.design.style < 12)
                .help("拍摄参数")
                .onChange(of: session.design.style) {
                    if session.design.style < 12 { metadata = false }
                }
                .popover(isPresented: $metadata) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(0..<7, id: \.self) { i in
                            Toggle(FrameDesign.labels[i], isOn: Binding(get: { session.design.fields.contains(i) },
                                set: { if $0 { session.design.fields.insert(i) } else { session.design.fields.remove(i) } }))
                                .toggleStyle(YilanCheckboxStyle(compact: true))
                        }
                    }
                    .padding(18)
                    .modifier(YilanPopoverBackdrop())
                }
            }
            Button { session.resetControls(signing: signing) } label: {
                YilanActionStyle.label("复原", symbol: "arrow.counterclockwise")
            }
            .buttonStyle(YilanActionStyle(.secondary, minWidth: 0, fontSize: YilanMetrics.smallLabelSize, expand: true))
        }
        .frame(maxWidth: 148)
        .font(.caption)
    }

    private var signatureEditor: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                if let png = session.design.signature.png {
                    // 用签名图时没有输入框，清除键跟在图旁边
                    if let image = NSImage(data: png) {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 26)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color(white: 0.91), in: RoundedRectangle(cornerRadius: YilanMetrics.compactMenuRadius, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    YilanClearButton(label: String(localized: "清除署名")) { session.clearSignature() }
                } else {
                    HStack(spacing: 4) {
                        YilanTextField("输入署名", text: $session.design.signature.text)
                            .focused($signatureFocused)
                        if !session.design.signature.text.isEmpty {
                            YilanClearButton(label: String(localized: "清除署名")) {
                                session.clearSignature()
                                signatureFocused = true
                            }
                        }
                    }
                        .frame(height: 24)
                        .padding(.leading, 9).padding(.trailing, session.design.signature.text.isEmpty ? 9 : 5)
                        .frame(maxWidth: 218, minHeight: 32)
                        .background(.black.opacity(0.23), in: Capsule())
                        .onChange(of: session.design.signature.text) {
                            if session.importing { session.cancelImport() }
                        }
                }
                Button {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.png, .jpeg]
                    if panel.runModal() == .OK, let url = panel.url { session.importSignature(url) }
                } label: { YilanActionStyle.label("导入签名图", symbol: "square.and.arrow.down") }
                    .buttonStyle(YilanActionStyle(.secondary, minWidth: 0, horizontalPadding: 14, fontSize: 12))
                if session.importing { YilanProgress().controlSize(.small).accessibilityLabel(Text("导入签名图")) }
                Toggle("导出后记住署名", isOn: $session.remember)
                    .toggleStyle(YilanCheckboxStyle(compact: true)).disabled(!session.design.signature.active)
                if session.hasMemory { YilanLinkButton(String(localized: "清除已存署名")) { session.forget() } }
            }
            if session.design.signature.png == nil {
                HStack(spacing: 12) {
                    ForEach(0..<6, id: \.self) { i in
                        Button { session.design.signature.effect = i } label: {
                            VStack {
                                Text(session.design.signature.text.isEmpty ? FrameDesign.effects[i] : session.design.signature.text)
                                    .font(.custom(["SnellRoundhand","BrushScriptMT","Didot","HelveticaNeue-Light","STSongti-SC-Bold","Baskerville-Bold"][i], size: 19))
                                    .tracking(i == 3 ? 3 : 0).lineLimit(1)
                                    .foregroundStyle(i == 4 ? Color.white : .black).padding(5)
                                    .background(i == 4 ? Color.red : .clear)
                                    .frame(maxWidth: 123, minHeight: 46).background(Color(white: 0.91))
                                    .clipShape(RoundedRectangle(cornerRadius: YilanMetrics.compactMenuRadius, style: .continuous))
                                    .padding(3)
                                Text(FrameDesign.effects[i])
                                    .fontWeight(session.design.signature.effect == i ? .semibold : .regular)
                            }
                        }
                        .buttonStyle(YilanItemStyle(selected: session.design.signature.effect == i, inset: 0, radius: YilanMetrics.fieldRadius))
                        .accessibilityLabel(Text(verbatim: FrameDesign.effects[i]))
                        .accessibilityAddTraits(session.design.signature.effect == i ? .isSelected : [])
                    }
                }
            }
        }.font(.caption)
    }

    @ViewBuilder private var overlayContent: some View {
        switch session.step {
        case .video:
            if let item = session.pending.first {
                VideoStillPicker(item: item, start: model.video.item?.url == item.url ? model.frameTime ?? .zero : .zero,
                                 multiple: items.count > 1, hasPhotos: items.contains { $0.format == .standard || $0.format == .raw },
                                 cancel: back, skip: session.skipVideos, choose: { session.prepare($0) }).id(item.id)
            }
        case .consent:
            if let source = session.previewOnly {
                FramePreviewConsent(source: source, position: session.position, total: session.selected.count,
                                    offersRest: session.hasMoreRaw, cancel: back,
                                    decide: { session.resolvePreview(source.id, use: $0, rest: $1) })
                    .id(source.id)
            }
        case .editing: EmptyView()
        case .confirm, .report: report
        default:
            FrameWorkDialog(session: session, stop: back).id(session.step)
        }
    }

    @ViewBuilder private var report: some View {
        if session.step == .confirm { exportPanel } else {
            FrameReportDialog(session: session, items: items, chooseFolder: chooseFolder, done: back)
        }
    }

    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("导出副本").yilanDialogTitle().padding(.bottom, YilanDialogMetrics.gap)
            HStack(spacing: 25) {
                VStack {
                    if !proofReady {
                        YilanProgress().frame(maxHeight: 260).accessibilityLabel(Text("正在读取照片…"))
                    } else if let preview {
                        Image(decorative: preview.image, scale: 1).resizable().scaledToFit().frame(maxHeight: 260)
                    } else if let issue { YilanInlineNote(issue, tone: .error) }
                    if let source = session.current {
                        let size = FrameComposition(size: source.size, design: session.design).canvas.size
                        Text(source.outputName(png: session.png))
                            .lineLimit(1).truncationMode(.middle)
                        Text(verbatim: "\(source.item.name)  ·  \(Int(size.width)) × \(Int(size.height))")
                            .lineLimit(1).truncationMode(.middle)
                            .font(.caption).foregroundStyle(YilanColor.textSecondary)
                        if let origin = session.sourceDescription(source) {
                            Text(verbatim: origin)
                                .font(.caption).foregroundStyle(YilanColor.textSecondary)
                        }
                    }
                    navigation
                }.frame(maxWidth: 335)
                VStack(alignment: .leading, spacing: 12) {
                    YilanSegments(String(localized: "格式"), options: [false, true], selection: $session.png,
                                  minimumHeight: 0, showsLabel: true) { $0 ? "PNG" : "JPEG" }
                    Text("保留原图，同名副本自动编号，不附带定位等个人信息。").foregroundStyle(YilanColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("可导出 \(session.sources.count-session.problems.count) 项，跳过 \(session.skippedCount) 项")
                    if !session.problems.isEmpty || session.skippedCount > 0 {
                        FrameResultList(session: session, items: items)
                    }
                }.frame(maxWidth: 335)
            }
            YilanDialogActions {
                Button("取消", action: back).buttonStyle(YilanActionStyle.confirmation(.secondary))
                Button("选择位置", action: chooseFolder)
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .disabled(!session.problems.isEmpty || !proofReady || preview == nil)
            }
        }
        .modifier(YilanDialogCard(width: 740))
        .padding(.vertical)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "导出副本")
        if panel.runModal() == .OK, let folder = panel.url { session.write(in: folder) }
    }
}

/// 每一组保留最近使用的那张样纸，离开这一组再返回不会跳回首款。
struct FrameShelfSelection {
    private var last: [Int: Int] = [:]

    mutating func remember(_ style: Int) {
        last[style / 3] = style
    }

    func lead(_ group: Int) -> Int { last[group] ?? group * 3 }
}

/// 固定五个组和每组三张样纸的身份。收放只改变位置与角度，避免快速换款时按钮销毁重建。
struct FrameShelf: View {
    let source: FrameSource
    @Binding var design: FrameDesign
    @State private var samples: [Int: DecodedImage] = [:]
    @State private var selection = FrameShelfSelection()
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = proxy.size.width < 540 ? 8 : 16
            let width = min(108, max(1, floor((proxy.size.width - 78 - gap * 4) / 7)))
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(FrameDesign.groups.indices, id: \.self) { group in
                    pack(group, width: width)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: YilanMetrics.coverExpandDuration),
                       value: design.style / 3)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .frame(height: 116)
        .onChange(of: design.style, initial: true) { selection.remember(design.style) }
        .task(id: source.id) {
            samples = [:]
            for id in FrameDesign.names.indices {
                let sample = try? await source.compose(source.thumbnail, design: FrameDesign(style: id), limit: 210)
                if Task.isCancelled { return }
                samples[id] = sample
            }
        }
    }

    private func pack(_ group: Int, width: CGFloat) -> some View {
        let open = design.style / 3 == group
        let lead = open ? design.style : selection.lead(group)
        let span = open ? width * 3 + 30 : width + 12
        return VStack(spacing: 6) {
            ZStack {
                ForEach(0..<3, id: \.self) { variant in
                    let id = group * 3 + variant
                    let front = lead == id
                    let side: CGFloat = front ? 0 : ((id - lead + 3) % 3 == 1 ? -1 : 1)
                    let name = open ? FrameDesign.names[id] : FrameDesign.groups[group]
                    Button { design.style = id } label: {
                        VStack(spacing: 2) {
                            Image(decorative: (samples[id] ?? source.thumbnail).image, scale: 1)
                                .resizable().scaledToFit().frame(width: width, height: 64)
                                .shadow(color: .black.opacity(0.42), radius: 3, y: 3)
                                .padding(3)
                            Text(FrameDesign.names[id])
                                .font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                                .frame(width: width, height: 15)
                                .opacity(open ? 1 : 0)
                        }
                        .padding(.bottom, 3)
                        .foregroundStyle(design.style == id ? YilanColor.selectionLabel : Color.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(YilanItemStyle(selected: design.style == id, inset: 0, radius: YilanMetrics.fieldRadius))
                    .accessibilityLabel(Text(verbatim: name))
                    .accessibilityAddTraits(design.style == id ? .isSelected : [])
                    .help(Text(verbatim: name))
                    .disabled(!open && !front)
                    .allowsHitTesting(open || front)
                    .accessibilityHidden(!open && !front)
                    .zIndex(front ? 1 : 0)
                    .rotationEffect(.degrees(open ? 0 : side * 8))
                    .offset(x: open ? CGFloat(variant - 1) * (width + 12) : side * 9, y: open ? 0 : 10)
                }
            }
            .frame(width: span, height: 90)
            Text(FrameDesign.groups[group])
                .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: span, height: 16)
                .foregroundStyle(open ? YilanColor.selectionLabel : Look.paper)
        }
    }
}
