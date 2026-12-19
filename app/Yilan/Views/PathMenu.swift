import AppKit
import SwiftUI

// 标题里的文件夹名按钮和路径菜单（v0.8 FT18，技术方案第五部分 3.2，规格 GO-77 至 GO-91、UI-23 至 UI-27）。
// 准备提交里只建空文件、登记进工程，甲包在这里写：
// - `FolderTitleButton`：文件夹名按钮，记下自己在窗口里的位置，点了弹出路径菜单；
// - `TitleFileLine`：标题里文件夹名下面的文件名一行；
// - 把 `PathMenuContent` 变成 `NSMenu`，在按钮下面弹出（`ContextMenuPresenter.popUp(_:below:)`）。
// TODO(甲)：FT18 路径菜单的界面部分
