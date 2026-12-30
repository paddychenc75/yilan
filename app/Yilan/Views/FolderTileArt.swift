import AppKit
import SwiftUI

/// VA4、VA7。封面只用已访问目录的已知文件，没找到封面不能推断文件夹为空。
@MainActor
enum FolderTileArt {
    /// 顶部路径菜单仍按原图标的固有尺寸缩放。
    static let artSize = CGSize(width: 66, height: 47)

    /// 叠册与照片共用 3:2 外框，三层纸张的上沿各露出一层纸厚。
    struct Stack {
        let back: CGRect
        let middle: CGRect
        let front: CGRect
        let leaf: CGFloat
        let mat: CGFloat

        init(in box: CGRect) {
            leaf = min(6, max(3, box.width * 0.0156))
            mat = min(4, max(1, box.width * 0.0108))
            back = CGRect(x: box.minX + box.width * 0.055, y: box.minY,
                          width: box.width * 0.89, height: box.height * 0.84)
            middle = CGRect(x: box.minX + box.width * 0.0275, y: box.minY + leaf,
                            width: box.width * 0.945, height: box.height * 0.9 - leaf)
            front = CGRect(x: box.minX, y: box.minY + 2 * leaf, width: box.width, height: box.height - 2 * leaf)
        }
    }

    private static var cache: [String: NSImage] = [:]

    /// 最近打开仅存十条。淘汰后可沿用上次浏览的位置，不跟进子目录或同名目录。
    static func coverURL(for folder: Subfolder, from recent: [RecentFolder], memory: FolderMemory? = nil) -> URL? {
        let path = folder.url.standardizedFileURL.path
        guard !RecentFolders.skipsCheck(path) else { return nil }
        let name: String
        if let record = recent.first(where: { $0.path == path }) {
            guard let cover = record.coverPath, (cover as NSString).deletingLastPathComponent == path else { return nil }
            name = (cover as NSString).lastPathComponent
        } else {
            guard let remembered = memory?.record(for: folder.url)?.lastFile else { return nil }
            name = remembered
        }
        guard !name.hasPrefix("."), !name.contains("/"), !name.contains("\0"),
              SupportedFormats.format(forExtension: (name as NSString).pathExtension) != nil else { return nil }
        return folder.url.appendingPathComponent(name, isDirectory: false)
    }

    private nonisolated static let coverLimit = AsyncLimiter(limit: 2)

    nonisolated static func loadCover(_ url: URL, store: ThumbnailStore) async -> Thumbnail? {
        guard !Task.isCancelled, url.isFileURL, !RecentFolders.skipsCheck(url.standardizedFileURL.path) else { return nil }
        await coverLimit.acquire()
        let result: Thumbnail?
        // 记录里的父目录或文件可能已被换成符号链接。重新核对属性，不跟进替身或隐藏文件。
        let url = URL(fileURLWithPath: url.path, isDirectory: false)
        if !Task.isCancelled,
           let parent = try? url.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           parent.isDirectory == true, parent.isSymbolicLink == false,
           let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isAliasFileKey, .isHiddenKey]),
           values.isSymbolicLink == false, values.isRegularFile == true, values.isAliasFile != true, values.isHidden != true,
           let item = FolderScanner.item(at: url), !Task.isCancelled {
            result = await store.thumbnail(for: item)
        } else { result = nil }
        await coverLimit.release()
        return result
    }

    /// 按网格档位和屏幕倍数缓存素面封皮。文件夹图案复用空态插图，降低饱和度。
    static func image(width: CGFloat, scale: CGFloat) -> NSImage? {
        let w = max(12, width.rounded())
        let key = "\(Int(w))@\(scale)"
        if let hit = cache[key] { return hit }
        let size = Stack(in: CGRect(x: 0, y: 0, width: w, height: (w * 2 / 3).rounded())).front.size
        let artwork = ZStack {
            LinearGradient(stops: [.init(color: Color(ink(0x2b3836)), location: 0),
                                   .init(color: Color(ink(0x202a29)), location: 0.6),
                                   .init(color: Color(ink(0x1c2322)), location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(ink(0x749891)).opacity(0.24), .clear],
                           center: UnitPoint(x: 0.04, y: -0.18), startRadius: 0, endRadius: w * 0.91)
            Image("VacantFolder").resizable().scaledToFit()
                .frame(width: min(125, max(40, w * 0.33)))
                .saturation(0.5)
                .shadow(color: .black.opacity(0.27), radius: 4, y: 2)
        }.frame(width: size.width, height: size.height).clipped()
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = max(scale, 1)
        guard let image = renderer.nsImage else { return nil }
        if cache.count > 16 { cache.removeAll() }
        cache[key] = image
        return image
    }

    nonisolated static func ink(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension Look {
    /// 文件夹格子的几种样子（VP-51、VP-52，folders.css `.ftile`）
    enum FolderTile {
        /// 悬停：缩略图区白 4.5%
        static let hover = NSColor.white.withAlphaComponent(0.045)
        /// 选中：玉青（外圈同照片格子的选中框）
        static let selected = NSColor(YilanColor.selection)
        /// 按下：白 10%，图不变暗
        static let pressed = NSColor.white.withAlphaComponent(0.1)
        /// 素面叠册和照片叠册的两层纸边。
        static let clothBack = [0x596662, 0x626e6b, 0x47534f].map { FolderTileArt.ink($0).cgColor }
        static let clothMiddle = [0x828e89, 0x939e9b, 0x717f7c].map { FolderTileArt.ink($0).cgColor }
        static let photoBack = [0x696c69, 0x888b86, 0x696b68].map { FolderTileArt.ink($0).cgColor }
        static let photoMiddle = [0xb8b9b1, 0xe0e0d8, 0xadaea8].map { FolderTileArt.ink($0).cgColor }
        static let paper = [0xefece2, 0xd1d0c8, 0xb2b2aa].map { FolderTileArt.ink($0).cgColor }
        static let name = FolderTileArt.ink(0xefece6)
        static let icon = FolderTileArt.ink(0xccccc5)
        static let picked = NSColor(YilanColor.selectionLabel)
        /// 照片拖到格子上（GF-112，同边栏行的落点 VP-19）：强调色 32% 的底
        static func dropFill(_ accent: NSColor) -> NSColor { accent.withAlphaComponent(0.32) }
        /// 落点外面一圈光：accentRing 25%
        static func dropGlow(_ ring: NSColor) -> NSColor { ring.withAlphaComponent(0.25) }
        static let dropRingWidth: CGFloat = 1.5
        static let dropGlowWidth: CGFloat = 2
        /// 落点时名字变白、中等
        static let dropName = NSColor.white
    }
}

/// 有无封面共用同一套叠册、名称和点按范围。只有照片缩略图到达后才替换素面封皮。
final class GridFolderCellView: NSView {
    private(set) var folder: Subfolder?
    private var metrics = GridMetrics(size: .default, width: 1280)
    private let pickBadge = PickBadge()
    private var isPicking = false
    func setPicking(_ picking: Bool, focused: Bool) {
        if pickBadge.superview == nil { addSubview(pickBadge) }
        isPicking = picking
        pickBadge.update(picking: picking, picked: isSelectedCell, focused: focused)
        updateSheets()
        needsLayout = true
    }
    private var isSelectedCell = false
    private var isHovered = false
    private var isPressed = false
    private var isDimmed = false
    private(set) var isDropTarget = false
    private var tracking: NSTrackingArea?

    var onMouseDown: ((Subfolder, NSEvent) -> Void)?
    var onMouseUp: ((Subfolder, NSEvent) -> Void)?
    var onContextClick: ((Subfolder, NSEvent) -> Void)?
    var onDrag: ((Subfolder, NSEvent) -> Void)?
    /// 读屏的“打开”动作（技术方案 3.5）
    var onOpen: ((Subfolder) -> Void)?

    private let printLayer = CALayer()
    private let backSheet = CAGradientLayer()
    private let middleSheet = CAGradientLayer()
    private let frontSheet = CAGradientLayer()
    private let artLayer = CALayer()
    private let coverLayer = CALayer()
    private var requestedCover: URL?
    private var coverTask: Task<Void, Never>?
    private(set) var displayedCover: URL?
    private let ringLayer = CAShapeLayer()
    private let dropLayer = CAShapeLayer()
    private let nameField = NSTextField(labelWithString: "")
    private let folderSymbol = NSImageView()
    private let openSymbol = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        printLayer.cornerRadius = Look.radiusTile
        printLayer.cornerCurve = .continuous
        ringLayer.fillColor = nil
        ringLayer.lineWidth = Look.tileSelected.ringWidth
        ringLayer.isHidden = true
        dropLayer.isHidden = true
        for sheet in [backSheet, middleSheet, frontSheet] {
            sheet.cornerRadius = Look.radiusTile
            sheet.cornerCurve = .continuous
            sheet.startPoint = CGPoint(x: 0, y: 0.35)
            sheet.endPoint = CGPoint(x: 1, y: 0.65)
            sheet.borderWidth = 1
            sheet.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
            sheet.shadowColor = NSColor.black.cgColor
            sheet.shadowOpacity = 0.22
            sheet.shadowRadius = 1
            sheet.shadowOffset = CGSize(width: 0, height: -1)
        }
        frontSheet.startPoint = .zero
        frontSheet.endPoint = CGPoint(x: 1, y: 1)
        frontSheet.colors = Look.FolderTile.paper
        frontSheet.locations = [0, 0.65, 1]
        frontSheet.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        frontSheet.shadowRadius = 6
        frontSheet.shadowOffset = CGSize(width: 0, height: 6)
        artLayer.cornerRadius = Look.radiusTile
        artLayer.cornerCurve = .continuous
        artLayer.masksToBounds = true
        artLayer.backgroundColor = FolderTileArt.ink(0x202a29).cgColor
        coverLayer.contentsGravity = .resizeAspectFill
        coverLayer.cornerCurve = .continuous
        coverLayer.masksToBounds = true
        frontSheet.addSublayer(artLayer)
        frontSheet.addSublayer(coverLayer)
        for l in [printLayer, backSheet, middleSheet, frontSheet, dropLayer, ringLayer] { layer?.addSublayer(l) }
        setCover(nil)
        folderSymbol.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        openSymbol.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        openSymbol.contentTintColor = Look.FolderTile.icon
        addSubview(folderSymbol)
        addSubview(openSymbol)
        nameField.alignment = .center
        nameField.usesSingleLineMode = true
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 1
        nameField.font = .systemFont(ofSize: 12, weight: .medium)
        nameField.textColor = Look.FolderTile.name
        nameField.backgroundColor = .clear
        addSubview(nameField)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityRoleDescription(String(localized: "文件夹"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func configure(folder: Subfolder, metrics: GridMetrics, selected: Bool, dimmed: Bool) {
        clearCover()
        self.folder = folder
        self.metrics = metrics
        isSelectedCell = selected
        isDimmed = dimmed
        let name = FolderDisplayName.name(of: folder.url)
        nameField.stringValue = name
        toolTip = name
        setAccessibilityLabel(name)
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: String(localized: "打开")) { [weak self] in
            guard let self, let folder = self.folder else { return false }
            self.onOpen?(folder)
            return true
        }])
        needsLayout = true
        applyState()
    }

    private func clearCover() {
        guard requestedCover != nil else { return }
        coverTask?.cancel()
        coverTask = nil
        requestedCover = nil
        displayedCover = nil
        setCover(nil)
    }

    private func setCover(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let plain = image == nil
        coverLayer.contents = image
        coverLayer.isHidden = plain
        artLayer.isHidden = !plain
        backSheet.colors = plain ? Look.FolderTile.clothBack : Look.FolderTile.photoBack
        middleSheet.colors = plain ? Look.FolderTile.clothMiddle : Look.FolderTile.photoMiddle
        backSheet.locations = plain ? nil : [0, 0.28, 1]
        middleSheet.locations = plain ? nil : [0, 0.26, 1]
        CATransaction.commit()
    }

    func showRecentCover(_ recent: [RecentFolder], memory: FolderMemory? = nil, store: ThumbnailStore? = nil) {
        clearCover()
        guard let folder, let url = FolderTileArt.coverURL(for: folder, from: recent, memory: memory) else { return }
        requestCover(url, for: folder, store: store)
    }

    private func requestCover(_ url: URL, for folder: Subfolder, store: ThumbnailStore? = nil) {
        coverTask?.cancel()
        requestedCover = url
        let thumbnails = store ?? (metrics.size.usesLargeThumbnails ? .large : .shared)
        coverTask = Task { [weak self] in
            let image = await FolderTileArt.loadCover(url, store: thumbnails)?.image
            guard !Task.isCancelled, let self, self.folder == folder, self.requestedCover == url else { return }
            self.coverTask = nil
            self.displayedCover = image == nil ? nil : url
            self.setCover(image)
        }
    }

    func setMetrics(_ metrics: GridMetrics) {
        let changed = self.metrics.size.usesLargeThumbnails != metrics.size.usesLargeThumbnails
        self.metrics = metrics
        if changed, let folder, let requestedCover { requestCover(requestedCover, for: folder) }
        needsLayout = true
    }

    func setSelected(_ selected: Bool) {
        guard selected != isSelectedCell else { return }
        isSelectedCell = selected
        applyState()
        needsLayout = true
    }

    func setDimmed(_ dimmed: Bool) {
        guard dimmed != isDimmed else { return }
        isDimmed = dimmed
        applyState()
    }

    /// 照片拖到这一格上、能放（GF-112）
    func setDropTarget(_ target: Bool) {
        guard target != isDropTarget else { return }
        isDropTarget = target
        applyState()
        needsLayout = true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        clearCover()
        folder = nil
        isPicking = false
        isHovered = false
        isPressed = false
        isDropTarget = false
        mouseDownEvent = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sheet in [backSheet, middleSheet, frontSheet] {
            sheet.removeAnimation(forKey: "transform")
            sheet.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }

    /// 缩略图区与照片共用 3:2 外框。
    var printFrame: CGRect {
        CGRect(x: GridMetrics.boxInset, y: GridMetrics.boxInset, width: metrics.size.box, height: metrics.size.boxHeight)
    }

    private var nameFrame: CGRect {
        let top = metrics.size.boxHeight + GridMetrics.boxInset + GridCellView.nameGap - 2
        let wanted = min(bounds.width, ceil(nameField.intrinsicContentSize.width) + 40)
        return CGRect(x: ((bounds.width - wanted) / 2).rounded(), y: top, width: wanted, height: GridMetrics.nameHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let p = printFrame
        pickBadge.place(in: p)
        printLayer.frame = p
        let scale = window?.backingScaleFactor ?? 2
        let stack = FolderTileArt.Stack(in: p)
        for (sheet, frame) in [(backSheet, stack.back), (middleSheet, stack.middle), (frontSheet, stack.front)] {
            // 悬停时有独立的位移。用原始中心和尺寸排版，避免在变换后的 frame 上重复计算。
            sheet.bounds = CGRect(origin: .zero, size: frame.size)
            sheet.position = CGPoint(x: frame.midX, y: frame.midY)
            sheet.shadowPath = CGPath(roundedRect: sheet.bounds, cornerWidth: Look.radiusTile,
                                      cornerHeight: Look.radiusTile, transform: nil)
        }
        artLayer.frame = frontSheet.bounds
        artLayer.contents = FolderTileArt.image(width: p.width, scale: scale)
        artLayer.contentsScale = scale
        coverLayer.frame = frontSheet.bounds.insetBy(dx: stack.mat, dy: stack.mat)
        coverLayer.cornerRadius = Look.radiusTile - stack.mat * 0.75
        let tile = Look.tileSelected
        let out = tile.ringGap + tile.ringWidth / 2
        ringLayer.frame = bounds
        ringLayer.path = CGPath(roundedRect: p.insetBy(dx: -out, dy: -out), cornerWidth: Look.radiusTile + out,
                                cornerHeight: Look.radiusTile + out, transform: nil)
        // 落点：强调色底 + 1.5 点 accentRing 内圈 + 外面 2 点 25% 的光（VP-52，同边栏行 VP-19）
        dropLayer.frame = bounds
        let glow = Look.FolderTile.dropGlowWidth
        let path = CGMutablePath()
        path.addRoundedRect(in: p.insetBy(dx: -glow, dy: -glow), cornerWidth: Look.radiusTile + glow, cornerHeight: Look.radiusTile + glow)
        dropLayer.path = path
        dropLayer.lineWidth = 0
        let n = nameFrame
        nameField.frame = n.insetBy(dx: 17, dy: 0).offsetBy(dx: 0, dy: 2)
        folderSymbol.frame = CGRect(x: n.minX, y: n.minY + 3, width: 14, height: 14)
        openSymbol.frame = CGRect(x: n.maxX - 13, y: n.minY + 3, width: 13, height: 14)
        CATransaction.commit()
        applyState()
    }

    private func applyState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let accent = NSColor(YilanColor.control)
        let ring = NSColor(Look.accentRing)
        let fill: NSColor
        if isDropTarget { fill = Look.FolderTile.dropFill(accent) }
        else if isPressed { fill = Look.FolderTile.pressed }
        else if isSelectedCell { fill = Look.FolderTile.selected }
        else if isHovered { fill = Look.FolderTile.hover }
        else { fill = .clear }
        printLayer.backgroundColor = fill.cgColor
        frontSheet.opacity = isDropTarget ? 0.71 : isPressed ? 0.91 : 1
        printLayer.borderWidth = isDropTarget ? Look.FolderTile.dropRingWidth : 0
        printLayer.borderColor = ring.cgColor
        dropLayer.fillColor = Look.FolderTile.dropGlow(ring).cgColor
        dropLayer.isHidden = !isDropTarget
        ringLayer.strokeColor = ring.cgColor
        ringLayer.isHidden = !isSelectedCell || isDropTarget
        nameField.textColor = isDropTarget ? Look.FolderTile.dropName : isSelectedCell ? Look.FolderTile.picked : Look.FolderTile.name
        folderSymbol.contentTintColor = isSelectedCell ? Look.FolderTile.picked : Look.FolderTile.icon
        alphaValue = isDimmed ? GridCellView.dimmedAlpha : 1
        CATransaction.commit()
        updateSheets()
    }

    /// 只移动纸张，不挪动点击区域、勾选按钮或名称。快速反向时从当前帧接着走。
    var reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        didSet { if oldValue != reducesMotion { updateSheets() } }
    }

    private func updateSheets() {
        openSymbol.isHidden = isPicking || !isHovered
        let motion = !reducesMotion && !isPicking && window != nil
        let raised = motion && !isSelectedCell && (isHovered || isDropTarget)
        let lift = raised ? FolderTileArt.Stack(in: printFrame).leaf * 1.26 : 0
        let scale: CGFloat = !motion ? 1 : isDropTarget ? 0.96 : isPressed ? 0.986 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func move(_ sheet: CALayer, _ transform: CATransform3D, duration: Double) {
            if !motion { sheet.removeAnimation(forKey: "transform") }
            guard !CATransform3DEqualToTransform(sheet.transform, transform) else { return }
            if motion {
                let animation = CABasicAnimation(keyPath: "transform")
                animation.fromValue = NSValue(caTransform3D: sheet.presentation()?.transform ?? sheet.transform)
                animation.toValue = NSValue(caTransform3D: transform)
                animation.duration = duration
                animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.19, 0.87, 0.2, 1)
                sheet.add(animation, forKey: "transform")
            }
            sheet.transform = transform
        }
        move(backSheet, CATransform3DMakeTranslation(0, -lift, 0), duration: 0.29)
        move(middleSheet, CATransform3DMakeTranslation(0, -lift / 2, 0), duration: 0.29)
        move(frontSheet, CATransform3DMakeScale(scale, scale, 1), duration: isPressed ? 0.07 : 0.155)
        CATransaction.commit()
    }

    /// 测试用
    var showsSelectionRing: Bool { !ringLayer.isHidden }
    var printFill: NSColor? { printLayer.backgroundColor.flatMap { NSColor(cgColor: $0) } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyState()
    }

    // MARK: - 鼠标（同照片格子：缩略图区和名字算格子，其余留白算空白，GF-48）

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, folder != nil, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        return printFrame.insetBy(dx: -2, dy: -2).contains(local) || nameFrame.contains(local) ? self : nil
    }

    func touches(_ rect: CGRect) -> Bool { printFrame.intersects(rect) || nameFrame.intersects(rect) }

    private var mouseDownEvent: NSEvent?

    override func mouseDown(with event: NSEvent) {
        guard let folder else { return }
        if event.modifierFlags.contains(.control) {
            onContextClick?(folder, event)
            return
        }
        mouseDownEvent = event
        isPressed = true
        applyState()
        onMouseDown?(folder, event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let folder, let down = mouseDownEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x, dy = event.locationInWindow.y - down.locationInWindow.y
        guard dx * dx + dy * dy > 16 else { return }
        mouseDownEvent = nil
        isPressed = false
        applyState()
        onDrag?(folder, down)
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        applyState()
        if mouseDownEvent != nil, bounds.contains(convert(event.locationInWindow, from: nil)), let folder { onMouseUp?(folder, event) }
        mouseDownEvent = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let folder else { return }
        onContextClick?(folder, event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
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

    /// 拖起时保留实际的叠册封面，避开文件名。
    func dragImage() -> NSImage? {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: printFrame) else { return nil }
        cacheDisplay(in: printFrame, to: bitmap)
        let image = NSImage(size: printFrame.size)
        image.addRepresentation(bitmap)
        return image
    }
}

/// 集合视图里的一个文件夹格子
final class GridFolderItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GridFolderItem")

    override func loadView() { view = GridFolderCellView() }

    var cell: GridFolderCellView { view as! GridFolderCellView }

    override func prepareForReuse() {
        super.prepareForReuse()
        cell.prepareForReuse()
    }
}

/// 筛选后只剩文件夹时，格子下面占满一行的说明（GF-73、GF-74，画板 562 变体）：“没有符合条件的照片” + 次按钮“清除筛选”
final class GridNoMatchRowView: NSView, NSCollectionViewElement {
    static let kind = "GridNoMatchRow"
    static let identifier = NSUserInterfaceItemIdentifier("GridNoMatchRow")
    /// 行高：上 18 + 按钮 28 + 下 6（folders.css `.grid-nomatch`）
    static let height: CGFloat = 52

    var onClear: (() -> Void)?
    private var host: NSHostingView<GridNoMatchRow>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let host = NSHostingView(rootView: GridNoMatchRow(onClear: { [weak self] in self?.onClear?() }))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        host.frame = bounds
        addSubview(host)
        self.host = host
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
}

/// 说明行本体：居中，字和按钮间隔 14；字 13 号白 62%；按钮是 VP-37 次按钮（高 28）
struct GridNoMatchRow: View {
    let onClear: () -> Void

    var body: some View {
        StateCardLine(text: String(localized: "没有符合条件的照片", comment: "GF-T09：筛选后只剩文件夹时格子下面的说明"),
                      button: String(localized: "清除筛选"), action: onClear)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }
}
