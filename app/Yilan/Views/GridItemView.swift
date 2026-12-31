import AppKit

/// 图标视图里一个格子的内容（VA4-06）：3:2 的缩略图区 + 一行文件名。
/// 用 AppKit 直接画：几千张快速滚动时比每格一个 SwiftUI 宿主视图轻得多
final class GridCellView: NSView {
    /// 这个格子现在显示的文件
    private(set) var item: MediaItem?
    private var metrics = GridMetrics(size: .default, width: 1280)
    private let pickBadge = PickBadge()
    private var picking = false
    func setPicking(_ picking: Bool, focused: Bool) {
        guard picking || self.picking else { return }
        if pickBadge.superview == nil { addSubview(pickBadge) }
        pickBadge.update(picking: picking && !thumbHidden, picked: isSelectedCell, focused: focused)
        // 只有进入、退出勾选时标签色点才要重新让位。焦点变化只重画勾选圈。
        if self.picking != picking {
            self.picking = picking
            needsLayout = true
        }
    }
    private var isSelectedCell = false
    private var isHovered = false
    private var isDimmed = false
    private var rating = 0
    private var thumbHidden = false
    /// 这次运行里大图显示过它的相机预览图（PV1 判断①）
    private var previewSeen = false
    /// 右上角的色点（从左到右，最多 3 个，TG1-03）
    private var tagColors: [TagColor] = []
    /// 受保护：左上角星标右边的小锁（LK1-02）
    private var locked = false
    /// 合成的一项的角标（v0.7 PR-49 至 PR-51）
    private var pairBadge: TypeBadge?
    private var thumbnail: Thumbnail?
    private var loadTask: Task<Void, Never>?
    private var tracking: NSTrackingArea?

    /// 点了这一格：文件、事件（看修饰键和点击次数）
    var onMouseDown: ((MediaItem, NSEvent) -> Void)?
    /// 在这一格上按下后没有拖动就松手
    var onMouseUp: ((MediaItem, NSEvent) -> Void)?
    /// 在这一格上点了右键
    var onContextClick: ((MediaItem, NSEvent) -> Void)?
    /// 在缩略图上按住拖动（拖出去，spec X8）
    var onDrag: ((MediaItem, NSEvent) -> Void)?

    private let boxLayer = CALayer()
    private let shadowLayer = CALayer()
    private let thumbLayer = CALayer()
    private let photoLayer = CALayer()
    private let firstEdge = CALayer()
    private let lastEdge = CALayer()
    /// 选中时缩略图外面的一圈（v0.8 UI-70、VP-34：2.5 点 accentRing，离图 2.5 点）。格子本身不再有底，文件名也不放在色块上
    private let ringLayer = CAShapeLayer()
    private let nameField = NSTextField(labelWithString: "")
    private var measuredNameWidth: CGFloat?
    private let ratingBadge = BadgeLabel()
    private let kindBadge = BadgeLabel()
    private let tagDots = TagDotsView()
    private let lockBadge = NSImageView()
    private let warning = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(retryFailedThumbnail),
                                               name: ThumbnailStore.retryNotification, object: nil)
        wantsLayer = true
        layer?.masksToBounds = false
        boxLayer.cornerRadius = 12
        boxLayer.cornerCurve = .continuous
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.5
        shadowLayer.shadowRadius = 7
        shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
        // 缩略图圆角 7（UI-74、radiusTile）；内圈 1 像素白 14%（thumbEdge），线宽在 layout 里按屏幕倍数算
        shadowLayer.cornerRadius = Look.radiusTile
        thumbLayer.cornerRadius = Look.radiusTile
        thumbLayer.cornerCurve = .continuous
        thumbLayer.masksToBounds = true
        thumbLayer.backgroundColor = Look.tilePlaceholder.cgColor
        thumbLayer.borderColor = NSColor(Look.thumbEdge).cgColor
        photoLayer.minificationFilter = .trilinear
        for layer in [firstEdge, lastEdge, photoLayer] { thumbLayer.addSublayer(layer) }
        ringLayer.fillColor = nil
        ringLayer.lineWidth = Look.tileSelected.ringWidth
        ringLayer.isHidden = true
        for l in [boxLayer, shadowLayer, thumbLayer, ringLayer] { layer?.addSublayer(l) }
        nameField.alignment = .center
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 1
        nameField.textColor = Look.tileName
        nameField.backgroundColor = .clear
        addSubview(nameField)
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        warning.contentTintColor = Look.tileWarning
        warning.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        warning.isHidden = true
        addSubview(warning)
        addSubview(ratingBadge)
        addSubview(kindBadge)
        // 色点下方 `0 0.5 2 黑 30%`（细节稿第 37 条）
        tagDots.shadow = { let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(Look.tagDotShadowOpacity); s.shadowBlurRadius = 1; s.shadowOffset = NSSize(width: 0, height: -0.5); return s }()
        addSubview(tagDots)
        // 小锁（设计稿 314）：16 × 16，白色实心小锁；v0.8 第二轮和别的角标一样是胶囊（这里是圆），底见 Look.badge（细节稿第 28、35 条）
        lockBadge.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        lockBadge.symbolConfiguration = .init(pointSize: 8.5, weight: .bold)
        lockBadge.contentTintColor = .white
        lockBadge.wantsLayer = true
        BadgeLabel.applyBadgeLook(to: lockBadge.layer, height: 16)
        lockBadge.isHidden = true
        lockBadge.setAccessibilityLabel(String(localized: "已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）"))
        addSubview(lockBadge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // MARK: - 内容

    func configure(item: MediaItem, metrics: GridMetrics, selected: Bool, rating: Int, dimmed: Bool) {
        let changedFile = self.item != item
        self.item = item
        self.metrics = metrics
        self.isSelectedCell = selected
        self.rating = rating
        self.isDimmed = dimmed
        nameField.stringValue = item.name
        nameField.font = Self.nameFont(selected: selected)
        measuredNameWidth = nil
        toolTip = item.name
        if changedFile {
            thumbnail = nil
            loadThumbnail()
        }
        needsLayout = true
        applyState()
        setAccessibilityLabel(item.name)
    }

    func setSelected(_ selected: Bool) {
        guard selected != isSelectedCell else { return }
        isSelectedCell = selected
        nameField.font = Self.nameFont(selected: selected)
        measuredNameWidth = nil
        applyState()
        needsLayout = true
    }

    func setRating(_ value: Int) {
        guard value != rating else { return }
        rating = value
        needsLayout = true
    }

    func setLocked(_ value: Bool) {
        guard value != locked else { return }
        locked = value
        needsLayout = true
    }

    func setTagColors(_ colors: [TagColor]) {
        guard colors != tagColors else { return }
        tagColors = colors
        needsLayout = true
    }

    func setPairBadge(_ badge: TypeBadge?) {
        guard badge != pairBadge else { return }
        pairBadge = badge
        needsLayout = true
    }

    func setPreviewSeen(_ seen: Bool) {
        guard seen != previewSeen else { return }
        previewSeen = seen
        needsLayout = true
    }

    func setDimmed(_ dimmed: Bool) {
        guard dimmed != isDimmed else { return }
        isDimmed = dimmed
        applyState()
    }

    /// 文件名 12 号（UI-74），选中时中等（VP-34）
    static func nameFont(selected: Bool) -> NSFont { .systemFont(ofSize: 12, weight: selected ? .medium : .regular) }

    /// 用哪个缩略图缓存：最大两档用大的（spec V5-04）
    private var store: ThumbnailStore { metrics.size.usesLargeThumbnails ? .large : .shared }

    /// 上次没读出来的再取一次（v0.8.1 BF15）
    @objc private func retryFailedThumbnail() {
        if thumbnail?.failed == true { loadThumbnail() }
    }

    private func loadThumbnail() {
        loadTask?.cancel()
        guard let item else { return }
        if let hit = store.cached(item) {
            thumbnail = hit
            return
        }
        // 大缩略图还没好时先用小的垫着，不显示占位块
        if metrics.size.usesLargeThumbnails, let small = ThumbnailStore.shared.cached(item) { thumbnail = small }
        let store = self.store
        loadTask = Task { [weak self] in
            guard let thumb = await store.thumbnail(for: item), !Task.isCancelled else { return }
            guard let self, self.item == item else { return }
            self.thumbnail = thumb
            self.needsLayout = true
        }
    }

    /// 缩略图大小那一档变了：换一份缩略图
    func reloadThumbnailForSize(_ metrics: GridMetrics) {
        let wasLarge = self.metrics.size.usesLargeThumbnails
        self.metrics = metrics
        if wasLarge != metrics.size.usesLargeThumbnails { loadThumbnail() }
        needsLayout = true
    }

    func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelLoading()
        item = nil
        thumbnail = nil
        isHovered = false
        mouseDownEvent = nil
        thumbHidden = false
        previewSeen = false
        tagColors = []
        locked = false
        pairBadge = nil
    }

    // MARK: - 布局

    /// 缩略图在格子里的位置
    private var thumbFrame: CGRect {
        let image = thumbnail?.image
        let aspect: CGFloat = image.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 1.5
        return metrics.thumbnailRect(aspect: aspect)
    }

    /// 缩略图在格子里的位置（切换动画用）
    var thumbnailFrame: CGRect { thumbFrame }

    private func layoutPhoto(in tile: CGRect) {
        let rect = thumbFrame.offsetBy(dx: -tile.minX, dy: -tile.minY)
        photoLayer.frame = rect
        let image = thumbnail?.image
        let horizontal = rect.height < tile.height
        let hasEdges = image != nil && rect.size != tile.size
        let samples = hasEdges ? thumbnail?.gridEdges(horizontalBands: horizontal) : nil
        if (photoLayer.contents as AnyObject?) !== image || (firstEdge.contents as AnyObject?) !== samples?.leading {
            firstEdge.contents = samples?.leading
            lastEdge.contents = samples?.trailing
            photoLayer.contents = image
        }
        guard hasEdges else { return }
        // 只铺真实画面之外的区域，透明 PNG 的透明部分也不会透出延色层。
        if horizontal {
            firstEdge.frame = CGRect(x: 0, y: 0, width: tile.width, height: rect.minY)
            lastEdge.frame = CGRect(x: 0, y: rect.maxY, width: tile.width, height: tile.height - rect.maxY)
        } else {
            firstEdge.frame = CGRect(x: 0, y: 0, width: rect.minX, height: tile.height)
            lastEdge.frame = CGRect(x: rect.maxX, y: 0, width: tile.width - rect.maxX, height: tile.height)
        }
    }

    /// 切换动画里过渡图正飞向这一格：缩略图、阴影、角标先不画，格子底色和文件名照常（spec V2-03）
    func setThumbnailHidden(_ hidden: Bool) {
        guard hidden != thumbHidden else { return }
        thumbHidden = hidden
        needsLayout = true
        // 落位那一刻立即露出来，不等下一轮布局，免得空一帧
        if !hidden { layoutSubtreeIfNeeded() }
    }

    /// 缩略图区下沿和文件名之间 9（UI-74）；格子总高照旧（GridMetrics），多出的空留在文件名下面
    static let nameGap: CGFloat = 9

    private var nameFrame: CGRect {
        let top = metrics.size.boxHeight + GridMetrics.boxInset + Self.nameGap - 2
        // 标签控件自己左右各有 2 点内边距，多留一点，不然没到格子宽度就开始省略
        // 布局、鼠标命中和框选共用同一份文本测量，格子变宽时重新裁到可用宽度。
        let width = measuredNameWidth ?? (ceil(nameField.attributedStringValue.size().width) + 20)
        measuredNameWidth = width
        let wanted = min(bounds.width, width)
        return CGRect(x: ((bounds.width - wanted) / 2).rounded(), y: top, width: wanted, height: GridMetrics.nameHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: metrics.size.boxHeight + GridMetrics.boxInset * 2)
        let t = metrics.tileRect
        pickBadge.place(in: t)
        pickBadge.isHidden = !picking || thumbHidden
        thumbLayer.frame = t
        shadowLayer.frame = t
        shadowLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: t.size), cornerWidth: Look.radiusTile,
                                        cornerHeight: Look.radiusTile, transform: nil)
        let failed = thumbnail?.failed == true
        layoutPhoto(in: t)
        thumbLayer.backgroundColor = (failed ? Look.tilePlaceholderFailed : Look.tilePlaceholder).cgColor
        thumbLayer.borderWidth = thumbnail?.image == nil ? 0 : Look.hairline(window?.backingScaleFactor ?? 2)
        thumbLayer.isHidden = thumbHidden
        // 选中框：外扩 gap + 线宽一半，圆角跟着放大，和缩略图同心
        let tile = Look.tileSelected
        let out = tile.ringGap + tile.ringWidth / 2
        let ringRect = t.insetBy(dx: -out, dy: -out)
        ringLayer.frame = bounds
        ringLayer.path = CGPath(roundedRect: ringRect, cornerWidth: Look.radiusTile + out, cornerHeight: Look.radiusTile + out, transform: nil)
        ringLayer.isHidden = !isSelectedCell || thumbHidden
        shadowLayer.isHidden = thumbnail == nil || thumbHidden
        warning.isHidden = !failed || thumbHidden
        warning.frame = CGRect(x: t.midX - 12, y: t.midY - 12, width: 24, height: 24)
        let n = nameFrame
        nameField.frame = n.insetBy(dx: 5, dy: 0).offsetBy(dx: 0, dy: 2)
        layoutBadges(in: t, failed: failed)
        if thumbHidden { ratingBadge.isHidden = true; kindBadge.isHidden = true; tagDots.isHidden = true; lockBadge.isHidden = true }
        CATransaction.commit()
    }

    private func layoutBadges(in t: CGRect, failed: Bool) {
        // 左上角星标（有星且没出错时）
        if rating > 0, !failed {
            ratingBadge.setRating(rating)
            ratingBadge.isHidden = false
            let s = ratingBadge.fittingSize
            ratingBadge.frame = CGRect(x: t.minX + 4, y: t.minY + 4, width: s.width, height: s.height)
        } else {
            ratingBadge.isHidden = true
        }
        // 小锁紧跟在星标右边（间距 3），没有星标时在最左上角；缩略图没出来、读不出来时不显示（LK1-02）
        if locked, thumbnail?.image != nil, !failed {
            let x = ratingBadge.isHidden ? t.minX + 4 : ratingBadge.frame.maxX + 3
            lockBadge.frame = CGRect(x: x, y: t.minY + 4, width: 16, height: 16)
            lockBadge.isHidden = false
        } else {
            lockBadge.isHidden = true
        }
        // 右上角色点：缩略图还没出来、读不出来时不画（TG1-06）；放不下时只有色点让位，和星标、小锁之间至少留 3（TG1-04）
        let leftEdge = !lockBadge.isHidden ? lockBadge.frame.maxX + 3 : ratingBadge.isHidden ? t.minX + 4 : ratingBadge.frame.maxX + 3
        let dotCount = tagColors.isEmpty || thumbnail?.image == nil || failed
            ? 0 : TagDotStyle.thumbnail.fitting(tagColors.count, in: t.maxX - (pickBadge.isHidden ? 4 : 34) - leftEdge)
        if dotCount > 0 {
            tagDots.setColors(Array(tagColors.prefix(dotCount)))
            let w = TagDotStyle.thumbnail.width(dotCount), h = TagDotStyle.thumbnail.outer
            tagDots.frame = CGRect(x: t.maxX - (pickBadge.isHidden ? 4 : 34) - w, y: t.minY + 4, width: w, height: h)
            tagDots.isHidden = false
        } else {
            tagDots.isHidden = true
        }
        // 右下角 RAW / 黄色「预览」/ GIF / 视频时长（缩略图还没生成时不画，spec PV1-02）
        var text: String?
        var preview = false
        var live = false
        var pair = false
        var duration = false
        if let item, thumbnail?.image != nil {
            switch TypeBadge.make(for: item, thumbnail: thumbnail, previewSeen: previewSeen, pair: pairBadge) {
            case .raw: text = "RAW"
            case .cameraPreview:
                text = String(localized: "预览", comment: "缩略图角标：这张 RAW 显示的是相机预览图（TX-P01）")
                preview = true
            case .gif: text = "GIF"
            case .duration(let d):
                text = Formatting.duration(d)
                duration = true
            case .rawPlus(let heif):
                text = heif ? "RAW + H" : "RAW + J"
                pair = true
            case .live:
                // 最小一档的竖图（宽 52）只画图标、不写字（PR-51）
                text = t.width >= 56 ? String(localized: "badge.live", defaultValue: "实况", comment: "缩略图、图标格子的角标：实况照片（英文 LIVE）") : ""
                live = true
            case nil: break
            }
        }
        // 黄色「预览」和合成的一项的角标在最小一档的竖图（宽 52）上也画（设计稿 339、PR-51）；其余角标沿用宽 56 起才画
        if let text, t.width >= 56 || ((preview || pair || live) && t.width >= 44) {
            if preview { kindBadge.setPreview(text) } else if live { kindBadge.setLive(text) }
            else if duration { kindBadge.setDuration(text) } else { kindBadge.setText(text) }
            kindBadge.isHidden = false
            let s = kindBadge.fittingSize
            kindBadge.frame = CGRect(x: t.maxX - 4 - s.width, y: t.maxY - 4 - s.height, width: s.width, height: s.height)
        } else {
            kindBadge.isHidden = true
        }
    }

    /// 选中、悬停、拖出时变淡的样子（v0.8 第二轮 UI-70、VP-34）：选中只给缩略图加一圈外框、文件名变亮，
    /// 格子没有底、文件名不放在色块上；悬停时格子的浅底、拖出时变淡照 0.7
    private func applyState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxLayer.backgroundColor = (isHovered && !isSelectedCell ? Look.tileHover : .clear).cgColor
        ringLayer.strokeColor = NSColor(Look.accentRing).cgColor
        ringLayer.isHidden = !isSelectedCell || thumbHidden
        nameField.textColor = isSelectedCell ? Look.tileNameSelected : Look.tileName
        alphaValue = isDimmed ? Self.dimmedAlpha : 1
        CATransaction.commit()
    }

    /// 拖出时变淡（0.7 的 40%）
    static let dimmedAlpha: CGFloat = 0.4

    /// 测试用：选中框画没画
    var showsSelectionRing: Bool { !ringLayer.isHidden }
    /// 测试用：格子本身没有底色（UI-70：选中只画外框）
    var tileBackgroundIsClear: Bool { (boxLayer.backgroundColor?.alpha ?? 0) == 0 }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyState()
    }

    // MARK: - 鼠标

    /// 只有缩略图本身和文件名算「项目」，格子里其余留白算空白（spec X1-07）：点在留白上会落到背景，可以起框。
    /// 藏起来的格子不接：集合视图把用不着的格子藏起来留着复用（换到项数少的文件夹后，原来那些位置上还留着
    /// 上一个文件夹的格子，item 还是旧文件）。系统的 hitTest 会跳过藏起来的视图，这里重写了，要自己判断；
    /// 不判断时在空白处点右键弹出的是旧文件的单项菜单（全灰），点一下会选中一个不在列表里的文件，
    /// 再按 G 进画廊就是一片空白（macOS 15 复查第 1、2 条）
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, item != nil, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        return metrics.tileRect.insetBy(dx: -2, dy: -2).contains(local) || nameFrame.contains(local) ? self : nil
    }

    private var mouseDownEvent: NSEvent?

    override func mouseDown(with event: NSEvent) {
        guard let item else { return }
        if event.modifierFlags.contains(.control) {
            onContextClick?(item, event)
            return
        }
        mouseDownEvent = event
        onMouseDown?(item, event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let item, let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x, dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy > 16 else { return }   // 拖动超过 4 点才算（spec X8-01）
        mouseDownEvent = nil
        onDrag?(item, down)
    }

    override func mouseUp(with event: NSEvent) {
        if mouseDownEvent != nil, bounds.contains(convert(event.locationInWindow, from: nil)), let item { onMouseUp?(item, event) }
        mouseDownEvent = nil
    }

    /// 这块区域（格子自己的坐标）碰没碰到缩略图或文件名（框选用，spec X1-08）
    func touches(_ rect: CGRect) -> Bool { metrics.tileRect.intersects(rect) || nameFrame.intersects(rect) }

    override func rightMouseDown(with event: NSEvent) {
        guard let item else { return }
        onContextClick?(item, event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        // 重排后格子换了位置：按鼠标现在在不在它上面重新判断，不然原来悬停的底色会留在别的格子上
        let inside = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        if inside != isHovered {
            isHovered = inside
            applyState()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyState()
    }
}

/// 图标视图缩略图上的小角标：v0.8 第二轮改成胶囊（细节稿第 28、35 条，参数表 `badge`）：
/// 底 #121315 58%，内圈 1 像素白 12%，下方 `0 0.5 1.5 黑 25%`；字 11 号半粗、等宽数字。高 16
final class BadgeLabel: NSView {
    private let field = NSTextField(labelWithString: "")
    static let height: CGFloat = 16

    /// 图标视图角标的字（参数表 `badge`：图标视图 11 号半粗、等宽数字）
    static var font: NSFont { .monospacedDigitSystemFont(ofSize: Look.badge.gridFontSize, weight: .semibold) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        Self.applyBadgeLook(to: layer, height: Self.height)
        field.font = Self.font
        field.textColor = .white
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// 角标的底（胶囊、玻璃色、内圈、阴影）：星标、时长、RAW、小锁共用。背后模糊（参数表 10 点、饱和 1.6）
    /// 在几千个格子上逐个开系统模糊太重，不做，底色照参数表
    static func applyBadgeLook(to layer: CALayer?, height: CGFloat) {
        guard let layer else { return }
        layer.cornerRadius = height / 2
        layer.cornerCurve = .continuous
        layer.backgroundColor = NSColor(Look.badge.fill).cgColor
        layer.borderWidth = 0.5
        layer.borderColor = NSColor(Look.badge.ring).cgColor
        let drop = Look.badge.shadow[0]
        layer.shadowColor = NSColor(drop.color).cgColor
        layer.shadowOpacity = 1
        layer.shadowRadius = drop.radius
        layer.shadowOffset = CGSize(width: 0, height: -drop.y)
    }

    private func plain() {
        Self.applyBadgeLook(to: layer, height: Self.height)
    }

    func setText(_ text: String) {
        field.font = Self.font
        field.attributedStringValue = NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.white, .font: Self.font])
        plain()
        needsLayout = true
    }

    /// 视频时长：前面的三角缩到 7 点，数字是主体（细节稿第 36 条）
    func setDuration(_ text: String) {
        let result = NSMutableAttributedString(string: "▶\u{2009}", attributes: [.foregroundColor: NSColor.white,
                                                                          .font: NSFont.systemFont(ofSize: 7, weight: .semibold),
                                                                          .baselineOffset: 1])
        result.append(NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.white, .font: Self.font]))
        field.attributedStringValue = result
        plain()
        needsLayout = true
    }

    /// 实况照片（设计稿 .bdg.pr-lv）：实况图标 10 + 字，间距 3；text 为空时只画图标
    func setLive(_ text: String) {
        field.font = Self.font
        let result = NSMutableAttributedString()
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold).applying(.init(paletteColors: [.white]))
        if let symbol = NSImage(systemSymbolName: "livephoto", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            attachment.image = symbol
            attachment.bounds = CGRect(x: 0, y: -1.5, width: symbol.size.width, height: symbol.size.height)
            result.append(NSAttributedString(attachment: attachment))
        }
        if !text.isEmpty {
            result.append(NSAttributedString(string: " " + text, attributes: [.foregroundColor: NSColor.white, .font: Self.font]))
        }
        field.attributedStringValue = result
        plain()
        needsLayout = true
    }

    /// 黄色「预览」（v0.6 设计稿 339）：底黑 62% 上叠 #FFD60A 24%，1pt 内描边 #FFE27A 38%，字 #FFE27A；v0.8 第二轮外形改胶囊
    func setPreview(_ text: String) {
        let ink = NSColor(Theme.previewTag)
        field.attributedStringValue = NSAttributedString(string: text, attributes: [.foregroundColor: ink, .font: Self.font])
        plain()
        layer?.backgroundColor = Look.previewBadgeFill.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = ink.withAlphaComponent(Look.previewBadgeRingOpacity).cgColor
        needsLayout = true
    }

    /// 星标：品牌暖黄的星 + 白色数字（设计稿 .bdg.s）；v0.8 第二轮和别的角标同一种胶囊底
    func setRating(_ rating: Int) {
        // 和 Theme.Brand.sun 同一个值（v0.7 LG1 起不再单独写死旧色值 #FFE2A0）
        let sun = NSColor(Theme.Brand.sun)
        let text = NSMutableAttributedString(string: "★", attributes: [.foregroundColor: sun, .font: NSFont.systemFont(ofSize: 9.5, weight: .bold)])
        text.append(NSAttributedString(string: "\u{2009}\(rating)", attributes: [.foregroundColor: NSColor.white, .font: Self.font]))
        field.attributedStringValue = text
        plain()
        needsLayout = true
    }

    override var fittingSize: NSSize {
        let s = field.attributedStringValue.size()
        // 左 5、右 6（polish.css `.tile .badge{padding:3px 6px 3px 5px}`）
        return NSSize(width: ceil(s.width) + 11, height: Self.height)
    }

    override func layout() {
        super.layout()
        let s = field.attributedStringValue.size()
        field.frame = CGRect(x: 3, y: ((bounds.height - s.height) / 2).rounded(.down), width: bounds.width - 4, height: ceil(s.height))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 集合视图的一项
final class GridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GridItem")

    override func loadView() { view = GridCellView() }

    var cell: GridCellView { view as! GridCellView }

    override func prepareForReuse() {
        super.prepareForReuse()
        cell.prepareForReuse()
    }
}
