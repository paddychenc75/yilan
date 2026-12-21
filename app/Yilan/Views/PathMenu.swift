import AppKit
import SwiftUI

// 标题里的文件夹名按钮和路径菜单（v0.8 FT18，技术方案第五部分 3.2，规格 GO-77 至 GO-91、UI-23 至 UI-27）。
// 路径菜单用系统菜单（NSMenu，规格 7.15 第 1 项按建议）：菜单开着时系统的跟踪循环接管键盘，一览的 KeyRouter 收不到评星键（GO-87 ④），
// Esc、点外面由系统关掉，关掉时不回调任何东西，模型一个字都没动（GO-85）。外形（圆角、打勾的位置、悬停颜色）由系统定。

/// 文件夹名按钮（UI-23、UI-24、UI-26）：文件夹图标（强调色，VP-05）、显示名（半粗，VP-06）、向下箭头；
/// 有文件名一行时按窗口宽排在名字下面或箭头后面
struct FolderTitleButton: View {
    let content: PathMenuContent
    /// 窗口宽（不是看图区宽）：< 900 按钮最宽 155，< 800 不显示名字（UI-24）
    let windowWidth: CGFloat
    /// 文件名一行（缩略图栏隐藏时，UI-26）；nil 不显示
    var fileLine: TitleFileLine? = nil
    /// 点了按钮：能不能弹（编辑中不弹，出警告条，GO-88 ②）
    let willOpen: () -> Bool
    let onChoose: @MainActor (PathMenuChoice) -> Void

    @State private var hovering = false
    @State private var pressed = false
    @State private var menuOpen = false
    @State private var anchor = MenuAnchor.Box()

    /// 尺寸（UI-23）
    static let iconSize: CGFloat = 22
    /// 文件夹图形的宽（高按 66 × 47 等比，约 14），在 22 的方块里居中
    static let folderArtWidth: CGFloat = 20
    static let chevronSize: CGFloat = 13
    static let iconGap: CGFloat = 7
    static let chevronGap: CGFloat = 5
    static let radius: CGFloat = 9
    static let maxWidth: CGFloat = 202
    static let maxWidthCompact: CGFloat = 155
    static let nameMax: CGFloat = 150
    /// 窗口窄于这些宽度时：按钮收窄、不写名字（UI-24），文件名一行和名字同一行（UI-26）
    static let compactBelow: CGFloat = 900
    static let iconOnlyBelow: CGFloat = 800

    private var showsName: Bool { windowWidth >= Self.iconOnlyBelow }
    /// 截图参数 `--shot-path-menu`：ShotRunner 发这个通知，按钮自己弹菜单（只在 DEBUG 里发）
    static let shotOpenMenu = Notification.Name("yilan.shot.pathMenu")
    /// 按钮里名字以外占的宽：左 5、图标 22、空 7、空 5、箭头 13、右 7
    static let chrome: CGFloat = 5 + iconSize + iconGap + chevronGap + chevronSize + 7
    /// 名字最宽：150，并且整个按钮不超过 202（窗口不到 900 宽时 155，UI-23、UI-24）
    private var nameMaxWidth: CGFloat {
        min(Self.nameMax, (windowWidth < Self.compactBelow ? Self.maxWidthCompact : Self.maxWidth) - Self.chrome)
    }
    /// 文件名一行在名字下面（≥ 900），否则跟在箭头后面
    private var fileLineBelow: Bool { fileLine != nil && windowWidth >= Self.compactBelow }

    var body: some View {
        if fileLineBelow, let fileLine {
            // 900 宽以上：文件名一行在按钮下面，左右各让 6（style.css `.topfile`）
            VStack(alignment: .leading, spacing: 0) {
                button
                fileLine.padding(.horizontal, 6)
            }
        } else {
            HStack(spacing: 3) {
                button
                // 窄窗：文件名一行跟在箭头后面 3（UI-26），放不下中间省略
                if let fileLine { fileLine.layoutPriority(-1) }
            }
        }
    }

    private var button: some View {
        Button(action: tapped) { label }
            .buttonStyle(PathButtonStyle(pressed: $pressed))
            .onHover { hovering = $0 }
            .help(Text(verbatim: Self.help(content.current.name)))
            .accessibilityLabel(Text(verbatim: Self.help(content.current.name)))
            .background(MenuAnchor(box: anchor))
            .fixedSize()
            .onReceive(NotificationCenter.default.publisher(for: Self.shotOpenMenu)) { _ in tapped() }
    }

    private var label: some View {
        HStack(spacing: Self.iconGap) {
            // 和图标视图的文件夹格子同一个青绿文件夹（VP-05、GF-10）：品牌色，不跟强调色（2026-12-21 负责人定，原来是强调色的系统图标）
            EmptyFolderArt(padded: false)
                .scaleEffect(Self.folderArtWidth / FolderTileArt.artSize.width)
                .frame(width: Self.folderArtWidth,
                       height: FolderTileArt.artSize.height * Self.folderArtWidth / FolderTileArt.artSize.width)
                .frame(width: Self.iconSize, height: Self.iconSize)
            HStack(spacing: Self.chevronGap) {
                if showsName {
                    Text(verbatim: content.current.name)
                        .font(.system(size: fileLineBelow ? 13 : 15, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: nameMaxWidth, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Self.chevronColor)
                    .rotationEffect(.degrees(menuOpen ? 180 : 0))
                    .frame(width: Self.chevronSize, height: Self.chevronSize)
            }
        }
        .padding(.vertical, fileLineBelow ? 2 : 5)
        .padding(.leading, 5)
        .padding(.trailing, 7)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(fill))
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }

    /// 底：按下 fillPress，菜单开着 fillOn，悬停 fillHover（VP-02）
    private var fill: Color {
        if pressed { return Look.fillPress }
        if menuOpen { return Look.fillOn }
        return hovering ? Look.fillHover : .clear
    }

    /// 下拉箭头（material.css `.path svg:last-child`：#BFC1C4）
    static let chevronColor = Color(red: 0xBF / 255, green: 0xC1 / 255, blue: 0xC4 / 255)

    /// 悬停提示和读屏（UI-T03）
    static func help(_ name: String) -> String {
        String(localized: "\(name) · 前往文件夹", comment: "标题里文件夹名按钮的悬停提示和读屏；%@ 是当前文件夹的显示名（UI-T03）")
    }

    private func tapped() {
        guard willOpen(), let view = anchor.view else { return }
        let menu = PathMenu.make(content, onChoose: onChoose)
        menuOpen = true
        // 先让“开着”的样子画出来，再弹（popUp 要等菜单关掉才返回）
        DispatchQueue.main.async {
            PathMenu.present(menu, below: view.bounds, in: view)
            menuOpen = false
            hovering = false
        }
    }
}

/// 按下时报给按钮（按下的底，VP-02）
private struct PathButtonStyle: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, now in pressed = now }
    }
}

/// 记下按钮背后的 NSView，弹菜单时按它的位置算（菜单左边和按钮左边对齐，GO-77）
struct MenuAnchor: NSViewRepresentable {
    @MainActor final class Box {
        weak var view: NSView?
    }
    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }

    /// 不接鼠标：点按交给上面的按钮
    final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// 把路径菜单的内容变成系统菜单（GO-78）
@MainActor
enum PathMenu {
    /// 名字太长时从中间省略（GO-79 的 265 宽约放得下这么多字），悬停写全名
    static let nameLimit = 36

    static func make(_ c: PathMenuContent, onChoose: @escaping @MainActor (PathMenuChoice) -> Void) -> NSMenu {
        ContextMenuPresenter.makeMenu(entries: entries(c, onChoose: onChoose))
    }

    /// 正在弹出的路径菜单（弹出期间有，关掉后为 nil）
    private(set) static weak var openMenu: NSMenu?
    /// 关菜单的做法（测试换成记一笔）
    static var closeMenu: @MainActor (NSMenu) -> Void = { $0.cancelTracking() }

    /// 弹出路径菜单，菜单关掉才返回。弹出期间菜单外的键照常执行时要把菜单关掉（GO-92）：
    /// 系统菜单开着时，不带 ⌘ 的键（评星键、字母、↑ ↓）和带方向键的组合（⌘↑、⌥⌘↑、⌥⌘↓）由菜单自己吃掉（后者在菜单里移动，不执行）；
    /// 其余的组合（⌃⌘S 等）照常交给 KeyRouter 执行，但系统不关菜单（本机 macOS 27.3 往一览的事件队列里放键实测）。
    /// 所以 KeyRouter 执行了一个键、或者菜单栏发了一个动作以后，调 closeIfOpen()
    static func present(_ menu: NSMenu, below rect: NSRect, in view: NSView) {
        let closer = began(menu)
        ContextMenuPresenter.popUp(menu, below: rect, in: view)
        ended(menu, closer)
    }

    /// 菜单弹出前：记下它、开始听菜单栏的动作（拆出来给测试用）
    static func began(_ menu: NSMenu) -> OtherMenuActionCloser {
        openMenu = menu
        return OtherMenuActionCloser(menu: menu)
    }

    /// 菜单关掉后
    static func ended(_ menu: NSMenu, _ closer: OtherMenuActionCloser) {
        closer.stop()
        if openMenu === menu { openMenu = nil }
    }

    /// 路径菜单开着就关掉（GO-92：⌃⌘S 这类键照常执行，并关掉菜单）
    static func closeIfOpen() {
        guard let menu = openMenu else { return }
        openMenu = nil
        closeMenu(menu)
    }

    /// 菜单栏里的项发了动作（按键执行了菜单栏的命令）：不是路径菜单自己的项就关掉路径菜单。听 NSMenu.didSendActionNotification
    @MainActor final class OtherMenuActionCloser: NSObject {
        weak var menu: NSMenu?
        let center: NotificationCenter

        init(menu: NSMenu, center: NotificationCenter = .default) {
            self.menu = menu
            self.center = center
            super.init()
            center.addObserver(self, selector: #selector(sent(_:)), name: NSMenu.didSendActionNotification, object: nil)
        }

        func stop() { center.removeObserver(self) }

        @objc private func sent(_ note: Notification) {
            guard let menu, let sender = note.object as? NSMenu, !PathMenu.isPart(sender, of: menu), PathMenu.openMenu === menu else { return }
            PathMenu.closeIfOpen()
        }
    }

    /// sender 是不是 menu 自己或它的子菜单
    static func isPart(_ sender: NSMenu, of menu: NSMenu) -> Bool {
        var m: NSMenu? = sender
        while let current = m {
            if current === menu { return true }
            m = current.supermenu
        }
        return false
    }

    static func entries(_ c: PathMenuContent, onChoose: @escaping @MainActor (PathMenuChoice) -> Void) -> [ContextMenuPresenter.Entry] {
        typealias Entry = ContextMenuPresenter.Entry
        func folder(_ f: PathMenuContent.Folder, checked: Bool = false, shortcut: MenuShortcut? = nil, enabled: Bool = true,
                    choice: PathMenuChoice) -> Entry {
            let short = shortened(f.name)
            return Entry(title: short, shortcut: shortcut, checked: checked, enabled: enabled, run: { onChoose(choice) },
                         image: f.symbol, toolTip: short == f.name ? nil : f.name)
        }
        var list: [Entry] = [folder(c.current, checked: true, choice: .current), .separator]
        list.append(Entry(title: String(localized: "上一个文件夹", comment: "“前往”菜单（GO-T02）"), shortcut: c.keys.previous,
                          enabled: c.siblingEnabled, run: { onChoose(.sibling(forward: false)) }, image: "chevron.up"))
        list.append(Entry(title: String(localized: "下一个文件夹", comment: "“前往”菜单（GO-T03）"), shortcut: c.keys.next,
                          enabled: c.siblingEnabled, run: { onChoose(.sibling(forward: true)) }, image: "chevron.down"))
        if !c.ancestors.isEmpty {
            list.append(.separator)
            list.append(Entry(title: String(localized: "上层文件夹", comment: "路径菜单的分组标题（GO-T14）"), header: true))
            for (i, a) in c.ancestors.enumerated() {
                list.append(folder(a, shortcut: i == 0 ? c.keys.parent : nil, enabled: c.ancestorsEnabled, choice: .ancestor(a.url)))
            }
        }
        if c.showsSidebarItem {
            list.append(.separator)
            list.append(Entry(title: String(localized: "显示文件夹边栏", comment: "空文件夹卡片的主按钮（UI-T23）；路径菜单最后一项，边栏没显示时，键另外显示（GO-T15）"),
                              shortcut: c.keys.sidebar, enabled: c.sidebarItemEnabled, run: { onChoose(.showSidebar) }, image: "sidebar.left"))
        }
        return list
    }

    /// 从中间省略（照 0.7 的习惯，名字太长一律中间省略）
    static func shortened(_ name: String) -> String {
        guard name.count > nameLimit else { return name }
        let keep = (nameLimit - 1) / 2
        return String(name.prefix(keep)) + "…" + String(name.suffix(nameLimit - 1 - keep))
    }

    /// `--shot-path-menu=dump`：菜单项和键写成文字（验收、实验用）
    static func describe(_ c: PathMenuContent) -> String {
        entries(c) { _ in }.map { e -> String in
            if e.header { return "## " + e.title }
            guard e.run != nil else { return "----" }
            var line = (e.checked ? "✓ " : "  ") + e.title
            if let k = e.shortcut { line += "  [" + describe(k) + "]" }
            if !e.enabled { line += "  (灰)" }
            return line
        }.joined(separator: "\n")
    }

    static func describe(_ k: MenuShortcut) -> String {
        var s = ""
        if k.control { s += "⌃" }
        if k.option { s += "⌥" }
        if k.shift { s += "⇧" }
        if k.command { s += "⌘" }
        let arrows: [Int: String] = [NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→"]
        if let scalar = k.key.unicodeScalars.first, let arrow = arrows[Int(scalar.value)] { return s + arrow }
        return s + k.key.uppercased()
    }
}

/// 标题里的文件名一行（UI-26，VP-07）：颜色标签点、保护锁、文件名、星级小标（★5，没星不写）。名字放不下时中间省略
struct TitleFileLine: View {
    let name: String
    /// 跟在箭头后面（窗口不到 900 宽）：12 号 #E1E1E1；在名字下面：11 号 #BFC1C3（style.css `.topfile`、`.compact .topfile`）
    var inline = false
    var tagColors: [TagColor] = []
    var tagNames = ""
    var locked = false
    var lockHelp: String? = nil
    var rating: Int? = nil
    /// 「相机预览图」小标签（原来跟在计数后面，C1-08）
    var previewTag: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if !tagColors.isEmpty { InfoRowTagDots(colors: tagColors, names: tagNames) }
            if locked { InfoRowLock(help: lockHelp) }
            Text(verbatim: name)
                .font(.system(size: inline ? 12 : 11, weight: .medium))
                .foregroundStyle(inline ? Color(white: 0xE1 / 255) : Color(red: 0xBF / 255, green: 0xC1 / 255, blue: 0xC3 / 255))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(-1)
            if let rating, rating > 0 { RatingBadge(rating: rating).fixedSize() }
            if let previewTag { PreviewTag(text: previewTag) }
        }
        .help(Text(verbatim: name))
    }
}
