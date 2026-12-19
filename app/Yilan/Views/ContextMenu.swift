import AppKit
import SwiftUI

/// 把 FileMenuItem 清单变成系统菜单并弹出来（spec M1、M2）
@MainActor
enum ContextMenuPresenter {
    /// 在鼠标位置弹出；upward 为 true 时菜单的左下角对着鼠标（缩略图栏里往上弹，spec M2-01）
    static func show(_ items: [FileMenuItem], upward: Bool = false, openWith: @escaping @MainActor () -> [FileMenuItem] = { [] },
                     perform: @escaping @MainActor (FileAction) -> Void) {
        let menu = make(items, openWith: openWith, perform: perform)
        popUp(menu, upward: upward)
    }

    /// 不针对文件的菜单（图标视图空白处，spec M5-01）：可以打勾
    struct Entry {
        var title = ""
        var shortcut: MenuShortcut? = nil
        var checked = false
        var enabled = true
        var run: (@MainActor () -> Void)? = nil
        /// 子菜单（v0.7「排序方式」，ST-15）：内容是 FileMenuItem 清单，选了交给 perform
        var submenu: [FileMenuItem]? = nil
        var perform: (@MainActor (FileAction) -> Void)? = nil
        /// 名字前面的图标（SF Symbols 的名字，v0.8 路径菜单 GO-78）
        var image: String? = nil
        /// 分组标题（NSMenuItem.sectionHeader，不能点；v0.8 路径菜单的“上层文件夹”，GO-T14）
        var header = false
        /// 悬停提示（名字太长、中间省略时写全名）
        var toolTip: String? = nil
        static let separator = Entry()
    }

    static func show(entries: [Entry]) {
        popUp(makeMenu(entries: entries), upward: false)
    }

    /// 把 Entry 清单变成系统菜单（图标视图空白处、v0.8 边栏的右键菜单共用）
    static func makeMenu(entries: [Entry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            if entry.header {
                menu.addItem(NSMenuItem.sectionHeader(title: entry.title))
                continue
            }
            if let children = entry.submenu, let perform = entry.perform {
                let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                item.submenu = make(children, perform: perform)
                item.isEnabled = entry.enabled
                menu.addItem(item)
                continue
            }
            guard let run = entry.run else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: entry.title, action: #selector(MenuTarget.fire(_:)), keyEquivalent: entry.shortcut?.key ?? "")
            item.keyEquivalentModifierMask = entry.shortcut?.modifierMask ?? []
            let target = MenuTarget(run)
            item.target = target
            item.representedObject = target
            item.isEnabled = entry.enabled
            item.state = entry.checked ? .on : .off
            item.toolTip = entry.toolTip
            if let symbol = entry.image, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                image.isTemplate = true
                item.image = image
            }
            menu.addItem(item)
        }
        menu.appearance = NSAppearance(named: .darkAqua)
        return menu
    }

    /// 在一个矩形下面弹出（v0.8 路径菜单，GO-77）：菜单左边和矩形左边对齐，顶边离矩形下边 gap。
    /// rect 是 view 里的坐标（view 是翻转的或不是都行，按 view 自己的坐标算）
    static func popUp(_ menu: NSMenu, below rect: NSRect, in view: NSView, gap: CGFloat = 4) {
        let y = view.isFlipped ? rect.maxY + gap : rect.minY - gap
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: y), in: view)
    }

    /// 在鼠标处弹出。菜单不挂在窗口上弹出时不继承窗口的深色外观，要自己设（设计师修改意见 2）。
    /// 左上角正好放在鼠标点上时，第一项会落在鼠标下面被高亮；往右、往下（往上弹时往上）各让开 2pt，弹出时没有高亮项（修改意见 3）
    static func popUp(_ menu: NSMenu, upward: Bool) {
        var point = NSEvent.mouseLocation
        point.x += 2
        if upward { point.y += menu.size.height + 2 } else { point.y -= 2 }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    static func make(_ items: [FileMenuItem], openWith: @escaping @MainActor () -> [FileMenuItem] = { [] },
                     perform: @escaping @MainActor (FileAction) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // 子菜单（打开方式、评星…）也是深色
        menu.appearance = NSAppearance(named: .darkAqua)
        // 色点一排悬停时要换字的那一行（紧跟在色点一排后面的「标签…」，TG2-03）
        var rowWaitingForLabel: TagRowView?
        for entry in items {
            switch entry.kind {
            case .separator:
                menu.addItem(.separator())
            case .header:
                // 「打开方式」分两段时的小标题：不能点（PR-172）
                menu.addItem(NSMenuItem.sectionHeader(title: entry.title))
            case .action(let action):
                let item = menuItem(entry.title, entry.shortcut, entry.enabled) { perform(action) }
                item.toolTip = entry.help
                // 名字后面的小灰字（v0.8 FV-83、FV-89）。高亮时系统把整项画成白的（实验 X17），不另换色
                if let note = entry.note { item.attributedTitle = noteTitle(entry.title, note) }
                // 打勾（排序方式子菜单里当前的方式和方向，v0.7 ST-13）
                if let mark = entry.mark { item.state = mark == .all ? .on : mark == .some ? .mixed : .off }
                if let app = entry.appIcon {
                    let icon = NSWorkspace.shared.icon(forFile: app.path)
                    icon.size = NSSize(width: 16, height: 16)
                    item.image = icon
                }
                menu.addItem(item)
                if let row = rowWaitingForLabel {
                    row.labelItem = item
                    rowWaitingForLabel = nil
                }
                // 按住 ⌥ 时替换成的那一项（spec CM-02）：系统的「备用项」，快捷键相同、多一个 ⌥
                if let alt = entry.alternate {
                    let item = menuItem(alt.title, alt.shortcut, entry.enabled) { perform(alt.action) }
                    item.isAlternate = true
                    menu.addItem(item)
                }
            case .submenu(let children):
                let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                item.submenu = make(children, openWith: openWith, perform: perform)
                item.isEnabled = entry.enabled
                menu.addItem(item)
            case .openWithMenu:
                // 子菜单打开时才问系统有哪些应用，不拖慢右键菜单弹出（技术方案 5.3）
                let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                let sub = NSMenu(title: entry.title)
                sub.autoenablesItems = false
                sub.appearance = NSAppearance(named: .darkAqua)
                let filler = LazySubmenu { openWith() } perform: { perform($0) }
                sub.delegate = filler
                item.representedObject = filler   // 让菜单项拿住它
                item.submenu = sub
                item.isEnabled = entry.enabled
                menu.addItem(item)
            case .tagRow(let dots):
                // 一排七个色点（TG2、设计稿 319）：自定义视图的菜单项，点一下打上或去掉，菜单关闭
                let item = NSMenuItem()
                let row = TagRowView(dots: dots) { perform(.tag(.color($0))) }
                // 受保护时整排置灰，悬停写原因（LK7-01）
                row.toolTip = entry.help
                item.view = row
                item.isEnabled = entry.enabled
                menu.addItem(item)
                rowWaitingForLabel = row
            }
        }
        return menu
    }

    /// 菜单项名字和后面小灰字之间的空（点），按画板 534、536 的观感定（X17：按真机效果微调）。
    /// 验收时量了笔画之间的空：设计稿中文 18.5、英文 17.5，原来的 15 在真机上是 17，改 16 后是 18
    static let noteGap: CGFloat = 16

    /// 标题 + 空 + 小灰字（10.5 号、tertiaryLabel 色；画板 534、536，实验 X17 的写法）。
    /// 标题那段要写菜单字体，不写系统会用 Helvetica 12 画
    static func noteTitle(_ title: String, _ note: String) -> NSAttributedString {
        let menuFont = NSFont.menuFont(ofSize: 0)
        let s = NSMutableAttributedString(string: title, attributes: [.font: menuFont])
        // 空用名字最后一个字的字距撑开：名字以右引号”结尾时，系统会把后面的空格吞掉，加在空格上的字距也就没了
        if s.length > 0 { s.addAttribute(.kern, value: noteGap, range: NSRange(location: s.length - 1, length: 1)) }
        s.append(NSAttributedString(string: note, attributes: [.font: NSFont.systemFont(ofSize: 10.5),
                                                               .foregroundColor: NSColor.tertiaryLabelColor]))
        return s
    }

    private static func menuItem(_ title: String, _ shortcut: MenuShortcut?, _ enabled: Bool, run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuTarget.fire(_:)), keyEquivalent: shortcut?.key ?? "")
        // 只在这个菜单开着的时候有效，不会注册成全局快捷键
        item.keyEquivalentModifierMask = shortcut?.modifierMask ?? []
        let target = MenuTarget(run)
        item.target = target
        item.representedObject = target   // 让菜单项拿住它
        item.isEnabled = enabled
        return item
    }
}

/// 打开时才填内容的子菜单
@MainActor
private final class LazySubmenu: NSObject, NSMenuDelegate {
    let build: @MainActor () -> [FileMenuItem]
    let perform: @MainActor (FileAction) -> Void

    init(_ build: @escaping @MainActor () -> [FileMenuItem], perform: @escaping @MainActor (FileAction) -> Void) {
        self.build = build
        self.perform = perform
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let built = ContextMenuPresenter.make(build(), perform: perform)
        for item in built.items {
            built.removeItem(item)
            menu.addItem(item)
        }
    }
}

@MainActor
private final class MenuTarget: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func fire(_ sender: Any?) { run() }
}

/// 这次鼠标按下算不算「右键」：右键、Control + 左键（触控板双指点按系统会报成右键）
@MainActor
enum ContextClick {
    static func matches(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        if event.type == .rightMouseDown { return true }
        return event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }
}

/// 只接右键的透明层（技术方案 3.5）：别的鼠标事件一律穿过去，不影响点按、悬停和滚动。
/// 盖在一个 SwiftUI 视图上，让它能响应右键（缩略图栏里的每个缩略图）
struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) { nsView.onRightClick = onRightClick }

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            ContextClick.matches(NSApp.currentEvent) ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { onRightClick?() }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { onRightClick?() } else { super.mouseDown(with: event) }
        }
    }
}

extension View {
    /// 右键（或 Control + 点按）时调用
    func onRightClick(_ action: @escaping () -> Void) -> some View {
        overlay(RightClickCatcher(onRightClick: action))
    }
}
