import Foundation

// 路径菜单的数据（v0.8 FT18，技术方案第五部分 3.2，规格 GO-77 至 GO-91）。
// 准备提交里只建空的扩展、登记进工程，甲包在这里写：
// - `PathMenuContent.make(folder:volumes:keymap:sidebarShown:canSwitch:)`：只按路径文字算，不读盘（GO-81）；
// - `choosePathMenuItem`：选了某一项以后才走现有的 `open(_:asFolder:via:)`、`goSiblingFolder`。
// TODO(甲)：FT18 路径菜单的数据部分
extension BrowserModel {
}
