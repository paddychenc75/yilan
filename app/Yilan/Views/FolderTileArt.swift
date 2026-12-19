import AppKit
import SwiftUI

// 图标视图的文件夹格子（v0.8 第六部分 FT25、FT29、FT31，技术方案 3.5，规格 GF-10 至 GF-15、GF-73、GF-83、GF-112，画板 556 至 562）。
// 图形直接用空文件夹卡片的青绿文件夹（EmptyFolderArt，VP-39），等比放大到缩略图区宽的 52%，带一层浅投影（VP-50）；
// 按“图的宽 × 屏幕倍数”缓存成 NSImage，格子大小滑杆拖动时最多重画几种尺寸。不用系统的蓝色文件夹图标。
// 格子本身用 AppKit 直接画（同照片格子 GridCellView）：几千个格子快速滚动时比 SwiftUI 宿主视图轻。

/// 文件夹格子的图
@MainActor
enum FolderTileArt {
    /// 图在缩略图区里占的宽（GF-10：52%）
    static let widthRatio: CGFloat = 0.52
    /// EmptyFolderArt 自己的大小（不算上下留白）
    static let artSize = CGSize(width: 66, height: 47)
    /// 渲染时四周多留的地方：左上的签往上伸出 5，自带的投影往下 8 + 模糊 14
    static let margin = EdgeInsets(top: 6, leading: 4, bottom: 18, trailing: 4)

    private static var cache: [String: NSImage] = [:]

    /// 图的宽为 width 点时的图（含四周留白，留白也按同一比例放大）
    static func image(width: CGFloat, scale: CGFloat) -> NSImage? {
        let w = max(8, width.rounded())
        let key = "\(Int(w))@\(scale)"
        if let hit = cache[key] { return hit }
        let factor = w / artSize.width
        let renderer = ImageRenderer(content: EmptyFolderArt(padded: false).padding(margin).environment(\.colorScheme, .dark))
        renderer.scale = factor * max(scale, 1)
        guard let image = renderer.nsImage else { return nil }
        image.size = CGSize(width: (artSize.width + margin.leading + margin.trailing) * factor,
                            height: (artSize.height + margin.top + margin.bottom) * factor)
        if cache.count > 16 { cache.removeAll() }
        cache[key] = image
        return image
    }

    /// 图（文件夹本体 66 × 47 那一块）在缩略图区 box 里居中时，整张图（含留白）的位置
    static func frame(in box: CGRect) -> CGRect {
        let w = (box.width * widthRatio).rounded()
        let factor = w / artSize.width
        let body = CGSize(width: w, height: artSize.height * factor)
        let origin = CGPoint(x: box.midX - body.width / 2, y: box.midY - body.height / 2)
        return CGRect(x: origin.x - margin.leading * factor, y: origin.y - margin.top * factor,
                      width: (artSize.width + margin.leading + margin.trailing) * factor,
                      height: (artSize.height + margin.top + margin.bottom) * factor)
    }
}

extension Look {
    /// 文件夹格子的几种样子（VP-51、VP-52，folders.css `.ftile`）
    enum FolderTile {
        /// 悬停：缩略图区白 4.5%
        static let hover = NSColor.white.withAlphaComponent(0.045)
        /// 选中：白 7%（外圈同照片格子的选中框）
        static let selected = NSColor.white.withAlphaComponent(0.07)
        /// 按下：白 10%，图不变暗
        static let pressed = NSColor.white.withAlphaComponent(0.1)
        /// 图的投影：0 3 6 黑 28%
        static let shadowOpacity: Float = 0.28
        static let shadowRadius: CGFloat = 3
        static let shadowY: CGFloat = 3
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

/// 图标视图里一个文件夹格子：缩略图区里是文件夹图，下面一行名字（中间省略，悬停出全名）。没有角标
final class GridFolderCellView: NSView {
    private(set) var folder: Subfolder?
    private var metrics = GridMetrics(size: .default, width: 1280)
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
    private let artLayer = CALayer()
    private let ringLayer = CAShapeLayer()
    private let dropLayer = CAShapeLayer()
    private let nameField = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        printLayer.cornerRadius = Look.radiusTile
        printLayer.cornerCurve = .continuous
        artLayer.contentsGravity = .resizeAspect
        artLayer.shadowColor = NSColor.black.cgColor
        artLayer.shadowOpacity = Look.FolderTile.shadowOpacity
        artLayer.shadowRadius = Look.FolderTile.shadowRadius
        artLayer.shadowOffset = CGSize(width: 0, height: Look.FolderTile.shadowY)
        ringLayer.fillColor = nil
        ringLayer.lineWidth = Look.tileSelected.ringWidth
        ringLayer.isHidden = true
        dropLayer.isHidden = true
        for l in [printLayer, dropLayer, artLayer, ringLayer] { layer?.addSublayer(l) }
        nameField.alignment = .center
        nameField.lineBreakMode = .byTruncatingMiddle
        nameField.maximumNumberOfLines = 1
        nameField.textColor = Look.tileName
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
        self.folder = folder
        self.metrics = metrics
        isSelectedCell = selected
        isDimmed = dimmed
        let name = FolderDisplayName.name(of: folder.url)
        nameField.stringValue = name
        nameField.font = GridCellView.nameFont(selected: selected)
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

    func setMetrics(_ metrics: GridMetrics) {
        self.metrics = metrics
        needsLayout = true
    }

    func setSelected(_ selected: Bool) {
        guard selected != isSelectedCell else { return }
        isSelectedCell = selected
        nameField.font = GridCellView.nameFont(selected: selected || isDropTarget)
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
        nameField.font = GridCellView.nameFont(selected: isSelectedCell || target)
        applyState()
        needsLayout = true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        folder = nil
        isHovered = false
        isPressed = false
        isDropTarget = false
    }

    /// 缩略图区（整个 4:3 的区域，GF-14 的底、选中框都画在它上面）
    var printFrame: CGRect {
        CGRect(x: GridMetrics.boxInset, y: GridMetrics.boxInset, width: metrics.size.box, height: metrics.size.boxHeight)
    }

    private var nameFrame: CGRect {
        let top = metrics.size.boxHeight + GridMetrics.boxInset + GridCellView.nameGap - 2
        let wanted = min(bounds.width, ceil(nameField.attributedStringValue.size().width) + 20)
        return CGRect(x: ((bounds.width - wanted) / 2).rounded(), y: top, width: wanted, height: GridMetrics.nameHeight)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let p = printFrame
        printLayer.frame = p
        let scale = window?.backingScaleFactor ?? 2
        let art = FolderTileArt.frame(in: p)
        artLayer.frame = art
        artLayer.contents = FolderTileArt.image(width: (p.width * FolderTileArt.widthRatio).rounded(), scale: scale)
        artLayer.contentsScale = scale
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
        nameField.frame = n.insetBy(dx: 5, dy: 0).offsetBy(dx: 0, dy: 2)
        CATransaction.commit()
        applyState()
    }

    private func applyState() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let accent = NSColor.controlAccentColor
        let ring = Look.AccentMix.ring(accent)
        let fill: NSColor
        if isDropTarget { fill = Look.FolderTile.dropFill(accent) }
        else if isPressed { fill = Look.FolderTile.pressed }
        else if isSelectedCell { fill = Look.FolderTile.selected }
        else if isHovered { fill = Look.FolderTile.hover }
        else { fill = .clear }
        printLayer.backgroundColor = fill.cgColor
        printLayer.borderWidth = isDropTarget ? Look.FolderTile.dropRingWidth : 0
        printLayer.borderColor = ring.cgColor
        dropLayer.fillColor = Look.FolderTile.dropGlow(ring).cgColor
        dropLayer.isHidden = !isDropTarget
        ringLayer.strokeColor = ring.cgColor
        ringLayer.isHidden = !isSelectedCell || isDropTarget
        nameField.textColor = isDropTarget ? Look.FolderTile.dropName : isSelectedCell ? Look.tileNameSelected : Look.tileName
        alphaValue = isDimmed ? GridCellView.dimmedAlpha : 1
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
        if mouseDownEvent != nil, let folder { onMouseUp?(folder, event) }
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

    /// 拖起时鼠标带着的图（GF-83）：文件夹图形，和格子里一样大
    func dragImage() -> NSImage? {
        FolderTileArt.image(width: (printFrame.width * FolderTileArt.widthRatio).rounded(), scale: window?.backingScaleFactor ?? 2)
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
        HStack(spacing: 14) {
            Text("没有符合条件的照片", comment: "GF-T09：筛选后只剩文件夹时格子下面的说明")
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: Look.FolderTile.noMatchText))
            Button(String(localized: "清除筛选"), action: onClear)
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(.top, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }
}

extension Look.FolderTile {
    /// 说明行的字：白 62%
    static let noMatchText = NSColor.white.withAlphaComponent(0.62)
}
