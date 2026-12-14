import AppKit
import SwiftUI

/// 填文件夹名字的输入框（v0.8 技术方案第零部分 1.2 共享接口）：常用文件夹设置页的名字框（FV-25、FV-26），
/// 新建文件夹、用所选项新建文件夹两个对话框（NF）共用这一个。
///
/// - `NSTextField` 包一层：拼音还在选字（`hasMarkedText()`）时不改绑定，选完字才算一次改动（实验 X19）。
/// - 样子照设计稿 `.fin8`：高 24、圆角 6、12.5 号字，底是黑 30%，里面一圈 1 的白 14% 描边；
///   有键盘焦点时外面一圈 3 的蓝色光圈（强调色 50%），`invalid` 时换成 3 的红色光圈（红 55%，不论有没有焦点）。
/// - 回车：有 `onSubmit` 时调它并吞掉；没有时交给窗口（对话框的默认按钮）。Esc 一律交给窗口。
/// - 焦点：`focusToken` 每变一次（不是 0），把光标放进框里；`selectAllOnFocus` 时全选，否则光标放在最后。
///
/// 焦点在框里时，会被菜单抢走的单键由 `KeyRouter` 直接交给输入框（第零部分 1.1 `KeyRouter` 的输入框规则），这里不用管
struct FolderNameField: View {
    @Binding var text: String
    /// 名字不合法：红色光圈
    var invalid: Bool = false
    var onSubmit: (() -> Void)? = nil
    /// 每变一次（不是 0）就把光标放进来
    var focusToken: Int = 0
    var selectAllOnFocus = false
    /// 读屏用的名字
    var accessibilityLabel: String? = nil
    /// 样子：设置页的小框（默认）或新建文件夹对话框里的大框
    var style: Style = .settings

    /// 两种尺寸（v0.8 设计稿）：设置页 `.fin8` 高 24；新建文件夹对话框 `.nf8 .in` 高 30、圆角 8、13 号字、底黑 35%、左右留 9
    struct Style: Equatable, Sendable {
        var height: CGFloat
        var cornerRadius: CGFloat
        var fontSize: CGFloat
        var backgroundAlpha: CGFloat
        var inset: CGFloat

        static let settings = Style(height: 24, cornerRadius: 6, fontSize: 12.5, backgroundAlpha: 0.3, inset: 8)
        static let dialog = Style(height: 30, cornerRadius: 8, fontSize: 13, backgroundAlpha: 0.35, inset: 9)
    }

    /// 设计稿 .fin8 的高度
    static let height: CGFloat = Style.settings.height

    var body: some View {
        // AppKit 那一层比框四边各大 3 点（画光圈），排版时收回去：外面看到的就是高 24（对话框 30）的框
        FolderNameFieldBox(text: $text, invalid: invalid, onSubmit: onSubmit, focusToken: focusToken,
                           selectAllOnFocus: selectAllOnFocus, accessibilityLabel: accessibilityLabel, style: style)
            .padding(-FolderNameFieldView.ring)
            .frame(height: style.height)
            .frame(maxWidth: .infinity)
    }
}

/// FolderNameField 里真正的 AppKit 视图
struct FolderNameFieldBox: NSViewRepresentable {
    @Binding var text: String
    var invalid: Bool
    var onSubmit: (() -> Void)?
    var focusToken: Int
    var selectAllOnFocus: Bool
    var accessibilityLabel: String?
    var style: FolderNameField.Style = .settings

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> FolderNameFieldView {
        let view = FolderNameFieldView(style: style)
        view.field.delegate = context.coordinator
        view.field.stringValue = text
        view.field.onFocusChange = { [weak view] focused in
            view?.focused = focused
        }
        view.field.setAccessibilityLabel(accessibilityLabel)
        view.invalid = invalid
        return view
    }

    func updateNSView(_ view: FolderNameFieldView, context: Context) {
        context.coordinator.parent = self
        let field = view.field
        // 组字期间框里的字和绑定本来就不一样，不能拿绑定盖回去
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !composing, field.stringValue != text {
            field.stringValue = text
        }
        view.invalid = invalid
        field.setAccessibilityLabel(accessibilityLabel)
        if focusToken != 0, focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            let selectAll = selectAllOnFocus
            // 等这一轮布局完、视图进了窗口再放焦点
            DispatchQueue.main.async { [weak view] in view?.takeFocus(selectAll: selectAll) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FolderNameFieldView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 160, height: style.height + 2 * FolderNameFieldView.ring)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FolderNameFieldBox
        var lastFocusToken = 0

        init(_ parent: FolderNameFieldBox) {
            self.parent = parent
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            // 拼音还在选字：不算改动（FV-26，实验 X19）
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
            if parent.text != field.stringValue { parent.text = field.stringValue }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            (note.object as? NameTextField)?.onFocusChange?(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)), let submit = parent.onSubmit {
                submit()
                return true
            }
            return false
        }
    }
}

/// 名字框里真正的文字框：只多一个“拿到焦点了”的通知（失去焦点由代理的 controlTextDidEndEditing 报）
final class NameTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }
}

/// 名字框的外壳：四边各留 3 点画光圈（不出自己的边界，不会被裁掉），里面是框（底、描边）和文字框
final class FolderNameFieldView: NSView {
    /// 光圈的宽
    static let ring: CGFloat = 3

    let field = NameTextField()
    private let box = NSView()
    private let ringLayer = CALayer()

    var focused = false { didSet { if focused != oldValue { updateRing() } } }
    var invalid = false { didSet { if invalid != oldValue { updateRing() } } }
    private let style: FolderNameField.Style

    init(style: FolderNameField.Style = .settings) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        ringLayer.cornerRadius = style.cornerRadius + Self.ring
        ringLayer.cornerCurve = .continuous
        ringLayer.borderWidth = Self.ring
        ringLayer.isHidden = true
        layer?.addSublayer(ringLayer)

        box.wantsLayer = true
        box.layer?.cornerRadius = style.cornerRadius
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(style.backgroundAlpha).cgColor
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        addSubview(box)

        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: style.fontSize)
        field.textColor = .white
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        box.addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        box.frame = bounds.insetBy(dx: Self.ring, dy: Self.ring)
        let h = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: style.inset, y: floor((box.bounds.height - h) / 2), width: max(0, box.bounds.width - 2 * style.inset), height: h)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.frame = bounds
        CATransaction.commit()
    }

    /// 点框里空白处也把光标放进去
    override func mouseDown(with event: NSEvent) {
        takeFocus(selectAll: false)
    }

    func takeFocus(selectAll: Bool) {
        guard let window else { return }
        window.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            let length = (field.stringValue as NSString).length
            editor.selectedRange = selectAll ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
        }
    }

    private func updateRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if invalid {
            ringLayer.borderColor = NSColor(red: 1, green: 69 / 255, blue: 58 / 255, alpha: 0.55).cgColor
            ringLayer.isHidden = false
        } else if focused {
            ringLayer.borderColor = NSColor(red: 10 / 255, green: 132 / 255, blue: 1, alpha: 0.5).cgColor
            ringLayer.isHidden = false
        } else {
            ringLayer.isHidden = true
        }
        CATransaction.commit()
    }
}
