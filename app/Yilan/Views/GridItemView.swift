import AppKit

/// 图标视图里一个格子的内容（设计稿 11，spec V1-02 至 V1-07）：4:3 的缩略图区 + 一行文件名。
/// 用 AppKit 直接画：几千张快速滚动时比每格一个 SwiftUI 宿主视图轻得多
final class GridCellView: NSView {
    /// 这个格子现在显示的文件
    private(set) var item: MediaItem?
    private var metrics = GridMetrics(size: .default, width: 1280)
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
    private let nameBackground = CALayer()
    private let nameField = NSTextField(labelWithString: "")
    private let ratingBadge = BadgeLabel()
    private let kindBadge = BadgeLabel()
    private let tagDots = TagDotsView()
    private let lockBadge = NSImageView()
    private let warning = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        boxLayer.cornerRadius = 12
        boxLayer.cornerCurve = .continuous
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.5
        shadowLayer.shadowRadius = 7
        shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
        shadowLayer.cornerRadius = 5
        thumbLayer.cornerRadius = 5
        thumbLayer.masksToBounds = true
        thumbLayer.contentsGravity = .resizeAspectFill
        thumbLayer.backgroundColor = NSColor(red: 28 / 255, green: 29 / 255, blue: 33 / 255, alpha: 1).cgColor
        thumbLayer.minificationFilter = .trilinear
        nameBackground.cornerRadius = 6
        nameBackground.cornerCurve = .continuous
        for l in [boxLayer, shadowLayer, thumbLayer, nameBackground] { layer?.addSublayer(l) }
        nameField.alignment = .center
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 1
        nameField.textColor = NSColor.white.withAlphaComponent(0.86)
        nameField.backgroundColor = .clear
        addSubview(nameField)
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        warning.contentTintColor = NSColor(red: 1, green: 214 / 255, blue: 10 / 255, alpha: 1)
        warning.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        warning.isHidden = true
        addSubview(warning)
        addSubview(ratingBadge)
        addSubview(kindBadge)
        tagDots.shadow = { let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.35); s.shadowBlurRadius = 1; s.shadowOffset = NSSize(width: 0, height: -0.5); return s }()
        addSubview(tagDots)
        // 小锁（设计稿 314）：16 × 16，圆角 5，底 #000 78%，白色实心小锁
        lockBadge.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        lockBadge.symbolConfiguration = .init(pointSize: 8.5, weight: .bold)
        lockBadge.contentTintColor = .white
        lockBadge.wantsLayer = true
        lockBadge.layer?.cornerRadius = 5
        lockBadge.layer?.cornerCurve = .continuous
        lockBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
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
        nameField.font = .systemFont(ofSize: metrics.size == .xs ? 11 : metrics.size >= .l ? 12.5 : 12,
                                     weight: selected ? .medium : .regular)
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
        nameField.font = .systemFont(ofSize: nameField.font?.pointSize ?? 12, weight: selected ? .medium : .regular)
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

    /// 用哪个缩略图缓存：最大两档用大的（spec V5-04）
    private var store: ThumbnailStore { metrics.size.usesLargeThumbnails ? .large : .shared }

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

    /// 切换动画里过渡图正飞向这一格：缩略图、阴影、角标先不画，格子底色和文件名照常（spec V2-03）
    func setThumbnailHidden(_ hidden: Bool) {
        guard hidden != thumbHidden else { return }
        thumbHidden = hidden
        needsLayout = true
        // 落位那一刻立即露出来，不等下一轮布局，免得空一帧
        if !hidden { layoutSubtreeIfNeeded() }
    }

    private var nameFrame: CGRect {
        let top = metrics.size.boxHeight + GridMetrics.boxInset * 2 + GridMetrics.nameGap
        // 标签控件自己左右各有 2 点内边距，多留一点，不然没到格子宽度就开始省略
        let wanted = min(bounds.width, ceil(nameField.attributedStringValue.size().width) + 20)
        return CGRect(x: ((bounds.width - wanted) / 2).rounded(), y: top, width: wanted, height: GridMetrics.nameHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: metrics.size.boxHeight + GridMetrics.boxInset * 2)
        let t = thumbFrame
        thumbLayer.frame = t
        shadowLayer.frame = t
        shadowLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: t.size), cornerWidth: 5, cornerHeight: 5, transform: nil)
        let failed = thumbnail?.failed == true
        thumbLayer.contents = thumbnail?.image
        thumbLayer.backgroundColor = (failed ? NSColor(red: 35 / 255, green: 36 / 255, blue: 40 / 255, alpha: 1)
                                             : NSColor(red: 28 / 255, green: 29 / 255, blue: 33 / 255, alpha: 1)).cgColor
        thumbLayer.isHidden = thumbHidden
        shadowLayer.isHidden = thumbnail == nil || thumbHidden
        warning.isHidden = !failed || thumbHidden
        warning.frame = CGRect(x: t.midX - 12, y: t.midY - 12, width: 24, height: 24)
        let n = nameFrame
        nameBackground.frame = n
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
            ? 0 : TagDotStyle.thumbnail.fitting(tagColors.count, in: t.maxX - 4 - leftEdge)
        if dotCount > 0 {
            tagDots.setColors(Array(tagColors.prefix(dotCount)))
            let w = TagDotStyle.thumbnail.width(dotCount), h = TagDotStyle.thumbnail.outer
            tagDots.frame = CGRect(x: t.maxX - 4 - w, y: t.minY + 4, width: w, height: h)
            tagDots.isHidden = false
        } else {
            tagDots.isHidden = true
        }
        // 右下角 RAW / 黄色「预览」/ GIF / 视频时长（缩略图还没生成时不画，spec PV1-02）
        var text: String?
        var preview = false
        var live = false
        var pair = false
        if let item, thumbnail?.image != nil {
            switch TypeBadge.make(for: item, thumbnail: thumbnail, previewSeen: previewSeen, pair: pairBadge) {
            case .raw: text = "RAW"
            case .cameraPreview:
                text = String(localized: "预览", comment: "缩略图角标：这张 RAW 显示的是相机预览图（TX-P01）")
                preview = true
            case .gif: text = "GIF"
            case .duration(let d): text = "▶ " + Formatting.duration(d)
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
            if preview { kindBadge.setPreview(text) } else if live { kindBadge.setLive(text) } else { kindBadge.setText(text) }
            kindBadge.isHidden = false
            let s = kindBadge.fittingSize
            kindBadge.frame = CGRect(x: t.maxX - 4 - s.width, y: t.maxY - 4 - s.height, width: s.width, height: s.height)
        } else {
            kindBadge.isHidden = true
        }
    }

    /// 选中、悬停、拖出时变淡的样子（设计稿第 07 章「选中样式」）
    private func applyState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let accent = NSColor.controlAccentColor
        boxLayer.backgroundColor = NSColor.white.withAlphaComponent(isSelectedCell ? 0.15 : isHovered ? 0.06 : 0).cgColor
        thumbLayer.borderColor = accent.cgColor
        thumbLayer.borderWidth = isSelectedCell ? 2.5 : 0
        nameBackground.backgroundColor = isSelectedCell ? accent.cgColor : NSColor.clear.cgColor
        nameField.textColor = isSelectedCell ? .white : NSColor.white.withAlphaComponent(0.86)
        alphaValue = isDimmed ? 0.4 : 1
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyState()   // 系统强调色变了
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
        return thumbFrame.insetBy(dx: -2, dy: -2).contains(local) || nameFrame.contains(local) ? self : nil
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
        if mouseDownEvent != nil, let item { onMouseUp?(item, event) }
        mouseDownEvent = nil
    }

    /// 这块区域（格子自己的坐标）碰没碰到缩略图或文件名（框选用，spec X1-08）
    func touches(_ rect: CGRect) -> Bool { thumbFrame.intersects(rect) || nameFrame.intersects(rect) }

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

/// 缩略图上的小角标（和缩略图栏里的一样）：高 15 / 16，圆角 5，黑底白字
final class BadgeLabel: NSView {
    private let field = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        field.font = .systemFont(ofSize: 9.5, weight: .semibold)
        field.textColor = .white
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func setText(_ text: String) {
        field.font = .systemFont(ofSize: 9.5, weight: .semibold)
        field.attributedStringValue = NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.white, .font: field.font!])
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        layer?.borderWidth = 0
        needsLayout = true
    }

    /// 实况照片（设计稿 .bdg.pr-lv）：实况图标 10 + 字，间距 3；text 为空时只画图标
    func setLive(_ text: String) {
        field.font = .systemFont(ofSize: 9.5, weight: .semibold)
        let result = NSMutableAttributedString()
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold).applying(.init(paletteColors: [.white]))
        if let symbol = NSImage(systemSymbolName: "livephoto", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            attachment.image = symbol
            attachment.bounds = CGRect(x: 0, y: -1.5, width: symbol.size.width, height: symbol.size.height)
            result.append(NSAttributedString(attachment: attachment))
        }
        if !text.isEmpty {
            result.append(NSAttributedString(string: " " + text, attributes: [.foregroundColor: NSColor.white, .font: field.font!]))
        }
        field.attributedStringValue = result
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        layer?.borderWidth = 0
        needsLayout = true
    }

    /// 黄色「预览」（v0.6 设计稿 339）：底黑 62% 上叠 #FFD60A 24%，1pt 内描边 #FFE27A 38%，字 #FFE27A
    func setPreview(_ text: String) {
        let ink = NSColor(red: 1, green: 226 / 255, blue: 122 / 255, alpha: 1)
        field.font = .systemFont(ofSize: 9.5, weight: .semibold)
        field.attributedStringValue = NSAttributedString(string: text, attributes: [.foregroundColor: ink, .font: field.font!])
        // 黄 24% 叠在黑 62% 上的结果（不透明度 1 - 0.38 × 0.76 ≈ 0.71）
        let yellow = 0.24 / (1 - 0.38 * 0.76)
        layer?.backgroundColor = NSColor(red: CGFloat(yellow), green: CGFloat(yellow * 214 / 255), blue: CGFloat(yellow * 10 / 255),
                                         alpha: CGFloat(1 - 0.38 * 0.76)).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = ink.withAlphaComponent(0.38).cgColor
        needsLayout = true
    }

    /// 星标：品牌暖黄的星 + 白色数字，底更深一些（设计稿 .bdg.s）
    func setRating(_ rating: Int) {
        // 和 Theme.Brand.sun 同一个值（v0.7 LG1 起不再单独写死旧色值 #FFE2A0）
        let sun = NSColor(Theme.Brand.sun)
        let text = NSMutableAttributedString(string: "★", attributes: [.foregroundColor: sun, .font: NSFont.systemFont(ofSize: 9.5, weight: .bold)])
        text.append(NSAttributedString(string: " \(rating)", attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 10.5, weight: .bold)]))
        field.attributedStringValue = text
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.borderWidth = 0
        needsLayout = true
    }

    override var fittingSize: NSSize {
        let s = field.attributedStringValue.size()
        return NSSize(width: ceil(s.width) + 12, height: 16)
    }

    override func layout() {
        super.layout()
        let s = field.attributedStringValue.size()
        field.frame = CGRect(x: 4, y: ((bounds.height - s.height) / 2).rounded(.down), width: bounds.width - 6, height: ceil(s.height))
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
