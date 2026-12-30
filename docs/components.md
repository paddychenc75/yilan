# 一览组件开发指南

[设计语言](design-v1.html#language) · [组件](design-v1.html#components) · [全部常量](design-v1.html#all) · [设计 Token 规范](design-tokens.md)

改系统控件的外观或尺寸，先找 [基础组件](../app/Yilan/Views/Components)。改菜单在什么状态出现、作用于哪些文件、按键交给谁，先找下表中的业务视图及其模型。两者通过值、`Binding` 和动作闭包连接。

## 组件与区块

[组件总览](design-v1.html#components)中的每一项都可以直接操作。点名称进入单项文档，查看输入、输出、状态、Swift 用法和替换约定。比如[图标按钮](design-v1.html#component/2)只接收图标、可读名称和动作，调用方决定上一张、播放或下一张。专用于查看大图的[翻页键](design-v1.html#motion/Look.pagerFadeIn)单独管理边缘响应和按下反馈。

区块把组件放进同一个任务里。[网格与分组](design-v1.html#grid)联动排序、日期和缩略图大小，[面板与目录](design-v1.html#sidebar)联动搜索、滚动与目录选择，[视频选帧](design-v1.html#video)联动时间轴、逐帧浏览和确认。替换组件后，先在详情页核对单次输入产生的结果，再在相关区块检查焦点、滚动位置和选择是否保持。

## 替换时由谁负责

| 想改什么 | 改动位置 | 要保留的约定 |
| --- | --- | --- |
| 品牌色、选中和反馈色 | [YilanColor](../app/Yilan/Views/Components/YilanColor.swift) | 业务页引用颜色用途，主操作的文字和背景一起核对。焦点环、选中框和进度分开取色。 |
| 常用尺寸、容器、按下和悬停 | [YilanMetrics 与样式](../app/Yilan/Views/Components/YilanComponents.swift) | 保留原有命中范围、默认键、取消键、禁用和辅助功能。 |
| 控件的外观和动效 | 下表组件的 `body` 或样式 | 初始化参数、选项身份、绑定的方向与类型、动作次数和时机不变。 |
| 目录、放映、导出等操作的含义 | [业务组件](#业务组件)及模型 | 集合、会话和任务生命周期由调用方持有。 |

## 基础组件对照

编号与状态总览一致。尺寸以 pt 计，取自 [YilanMetrics](../app/Yilan/Views/Components/YilanComponents.swift) 和各组件的默认布局。系统绘制的轮廓、滑块、焦点环会随控件尺寸、外观和 macOS 版本变化。例如分段选择器的布局最小高度是 32，示例里的可见轨道约高 24。替换时分别核对布局、可见轮廓和点击范围。

| 组件与源码 | 用途、交互与状态 | 尺寸与辅助功能 | 替换约定与验收要点 |
| --- | --- | --- | --- |
| 01 [操作按钮 · YilanActionStyle](../app/Yilan/Views/Components/YilanComponents.swift#L132) | 确认、取消或移除。角色为 `.primary`、`.accent`、`.secondary`、`.destructive`。 | 常规高 34、最小宽 72、字号 13。见[15 个按钮示例](#按钮的形态与密度)。系统按钮保留破坏性角色和禁用语义。 | 调用处指定默认键和取消键。在[选帧](../app/Yilan/Views/VideoStillPicker.swift)中核对回车、Esc 和禁用。一次确认只提交一次。 |
| 02 [工具组 · YilanItemStyle](../app/Yilan/Views/Components/YilanComponents.swift#L70) | [顶栏](../app/Yilan/Views/ViewingToolbar.swift)内每个按钮独立响应。禁用、按下、选中、悬停依次优先。 | 底色默认内缩 2，悬停和选择过渡 0.12 秒。各按钮保留自己的命中范围、焦点和名称。 | `YilanControlState` 只绘制一层反馈。按下后移出、松开和窗口失焦均不留悬停底。 |
| 03 [图标按钮 · YilanIconButton](../app/Yilan/Views/Components/YilanChoice.swift#L185) | 只有图标的操作，例如[拷贝当前画面](../app/Yilan/Views/VideoControlBar.swift)。可传选中状态和提示。 | 默认圆形直径 32，符号字号 15。传入可读名称，选中时加选中标记。 | 保留提示和动作闭包。核对圆形边缘命中、相邻按钮切换、禁用时无动作。 |
| 04 [分段选择 · YilanSegments](../app/Yilan/Views/Components/YilanChoice.swift#L4) | [排序方向、分组](../app/Yilan/Views/ArrangementMenu.swift)等短标签互斥选择。绑定系统分段 `Picker`。 | 默认最小高 32，紧凑处可传 `minimumHeight: 0`。仅图标的段也须有可读名称。 | 以业务值作 `tag`。重排或外部改值后选中项正确，方向键切换不重复写入。 |
| 05 [单选行 · YilanChoiceRow](../app/Yilan/Views/Components/YilanChoice.swift#L146) | [特效菜单](../app/Yilan/Views/ViewingEffects.swift)等完整标题选项。按钮回传动作，调用处管理互斥关系。 | 默认高 34，带第二行说明的 48，倍速菜单 28。圆角 10，左 12、右 10，间距 8，行间 2。依次是图标、名字、数值、快捷键、勾，勾的位置 16 × 16 始终留着。 | 核对选中前后标题不跳动、读屏不重复朗读勾号。是否关闭菜单由外层决定。 |
| 06 [开关 · YilanToggleStyle](../app/Yilan/Views/Components/YilanInput.swift#L115) | 即时生效的布尔设置。[设置行](../app/Yilan/Views/SettingsView.swift)可用 `YilanSwitch` 隐藏重复标题。 | 最小宽 32，带标签最小高 32，隐藏标签最小高 20。`YilanSwitch` 另设最小 38 × 22 并保留名称。 | 复用系统 `Toggle`。核对标签长短不影响同列对齐，禁用后仍可分辨开关位置。 |
| 07 [复选框 · YilanCheckboxStyle](../app/Yilan/Views/Components/YilanInput.swift#L124) | [删除确认](../app/Yilan/Views/DeleteConfirm.swift)等独立选项。保留系统未选、已选和混合状态。 | 最小宽 16，带标签最小高 32，紧凑或隐藏标签时最小高 20。 | 保留原 `Toggle` 配置。核对点击标签和键盘切换，禁用不改值，混合值不丢失。 |
| 08 [搜索框 · YilanSearchField](../app/Yilan/Views/Components/YilanInput.swift#L4) | 绑定查询文字。[侧栏](../app/Yilan/Views/SidebarView.swift)与[设置](../app/Yilan/Views/SettingsView.swift)传入焦点绑定，宿主处理提交和 Esc。 | 独立、侧栏、设置分别高 32、31、28，圆角 9。清除键单独命名，放大镜不参与朗读。 | 保留输入法组字和系统选区。独立模式按 Esc 先清空并保留焦点，空框再按才退出。 |
| 09 [浮层 · YilanPanel](../app/Yilan/Views/Components/YilanComponents.swift#L196) | [圆角大图](../app/Yilan/Views/RootView+Stage.swift)等浮层的材质、描边和阴影。减少透明度时核对实底。 | 默认圆角 22，内容决定宽高。装饰层不拦截点击。 | 外层负责关闭、滚动和焦点。短窗仍可触达末项，操作浮层不触发底层快捷键。 |
| [弹出面板 · YilanPopover](../app/Yilan/Views/Components/YilanPopover.swift) | [筛选](../app/Yilan/Views/FilterViews.swift)、[排序](../app/Yilan/Views/ArrangementMenu.swift)的底色、箭头、标题行和分区标题。 | 宽 320，圆角 18，深底 95%。单选用玉青实底，多选用玉青描边。 | 窗口内用 `YilanPopoverSurface`，系统弹窗用 `YilanPopoverBackdrop`。特效、放映选项及其子菜单、缩放、标签、相机预览图、相框拍摄参数都用后者。面板标题用 `.yilanPopoverTitle()`。关闭由外层处理。 |
| [提示卡 · YilanNotice](../app/Yilan/Views/Components/YilanNotice.swift) | [顶部提示](../app/Yilan/Views/StarBar.swift)和[新版本提示](../app/Yilan/Views/UpdateViews.swift)。 | 底和圆角同弹出面板，图标块 34，标题 13，正文 12。 | 只有“知道了”一个动作时不传 `close`。 |
| [确认框 · YilanDialog](../app/Yilan/Views/Components/YilanDialog.swift) | [移到废纸篓](../app/Yilan/Views/DeleteConfirm.swift)、[批量](../app/Yilan/Views/BatchViews.swift)、[新建文件夹](../app/Yilan/Views/NewFolderDialog.swift)、[结果](../app/Yilan/Views/OpReportViews.swift)、快捷键和格式的框，[相框流程](../app/Yilan/Views/FrameDialogs.swift)的预览图提示、进度和结果。压暗底单独用 `YilanDim`。 | 宽 400，圆角 18，四边 18，窗口窄时左右各留 16。左边是照片 84 × 56 或图标 40，右边标题 14 半粗、说明 12，都靠左。按钮高 32，靠右。读屏标成模态。 | 左边和标题用 `YilanDialogHead`，补充说明用 `YilanDialogBox`，清单用 `YilanDialogList`，超过 5 行滚动。只有“好”的框传 `escape`，Esc 等于“好”。有“取消”的框由取消键接 Esc。等待用 `YilanWorkDialog`。更新说明、导出确认和[选取视频帧](../app/Yilan/Views/VideoStillPicker.swift)只用外壳 `YilanDialogCard`，传自己的宽度。 |
| [提示条 · YilanToastBar](../app/Yilan/Views/Components/YilanToast.swift) | [底部提示](../app/Yilan/Views/BottomToastView.swift)、[顶部提示和 RAW 解码](../app/Yilan/Views/StateCards.swift)、标签、找文件夹、核对、批量进度、检查更新。右边的按钮用 `YilanToastAction`。 | 高 34，字号 12，左右 16，带按钮时右边 4，按钮高 26。折成两行时高 50。 | 宽度跟内容走，先截文字。会折行的提示和警告条用 `YilanToastSurface`，警告传 `solid: true` 用实底。撤销类按钮传 `shortcut: "⌘Z"`。鼠标停在上面或键盘焦点在按钮上时不消失，出现时读屏念一遍。 |
| [下拉 · YilanDropdown](../app/Yilan/Views/Components/YilanDropdown.swift) | [排序方式](../app/Yilan/Views/ArrangementMenu.swift)、[短片的几项设置](../app/Yilan/Views/MovieEditor.swift)。设置里的 `YilanCompactMenu` 也是它的小号。别的按钮要弹同样的列表，加 `YilanDropdownAnchor`，例如短片的配声。 | 小号高 24、圆角 7，大号高 30、圆角 9、宽 142。列表圆角 18，内距 6，行高 34，带说明的 48。单行最多露 8 行，带说明的 6 行。 | 列表和按钮右边对齐，离按钮 4，放不下往上开，再放不下开在旁边。空格或 ↓ 打开，Esc 和点别处只关列表。右键菜单、菜单栏和标题栏的“更多”仍用系统菜单。 |
| [分隔线 · YilanDivider](../app/Yilan/Views/Components/YilanParts.swift) | 列表行、面板分区和工具条的几组按钮之间。 | 横线粗 1，竖线 1 × 16，白 12%。浮在照片上的控制条里用 24%，提高对比度时 38%。 | 不用系统的 `Divider()`，`LookUsageTests` 会检查。 |
| [小标签 · YilanTag](../app/Yilan/Views/Components/YilanParts.swift) | 文件类型、版本号、“新”、相机预览图、“正在看”。 | 小号高 16、圆角 5、字 10.5，大号高 20、圆角 6、字 11.5。 | 筛选条件和照片标签是胶囊，不用它。 |
| [文字链接按钮 · YilanLinkButton](../app/Yilan/Views/Components/YilanParts.swift) | 清除筛选、清除已存署名、本组全部设为默认。 | 高 24，字 12，左右 6，圆角 7。文字和旁边对齐，底往外多出 6。 | 空状态里用带底的按钮。 |
| [圆形播放键 · YilanPlayButton](../app/Yilan/Views/Components/YilanParts.swift) | 视频控制条、放映条、从视频取一帧。 | 直径 36，图形 15。主要的玉青底，旁边已有玉青主按钮时传 `quiet: true`。 | 快捷键、悬停说明和读屏的字由调用处给。 |
| [行内提示 · YilanInlineNote](../app/Yilan/Views/Components/YilanParts.swift) | 名字不合规、快捷键冲突、找不到文件夹，跟在那一项下面。 | 图标 12，字 11.5，行高 16。出错红，提醒黄，说明用次要文字。 | 出错和提醒一定带图标，出现时读屏读一遍。 |
| [关闭键 · YilanCloseButton](../app/Yilan/Views/Components/YilanChoice.swift) | 筛选、排序、提示卡、信息面板、短片窗口右上角。筛选条件和标签里的小叉用 `YilanClearButton`。 | 圆形 24，图形 13。小叉画出来 16，能点 24。标签上画 14，能点 18 × 22。 | 查找框、相框署名的清除键也用小叉，清完焦点回到输入框。底片上“正在看 RAW”小标整块是一个按钮，里面的叉只是图形。 |
| 10 [滚动区域 · YilanScrollView](../app/Yilan/Views/Components/YilanScrollView.swift#L179) | SwiftUI 纵向列表。需要双向定位时传 `Binding<ScrollPosition>`。 | 使用系统紧凑滑块，保留内容原有尺寸、键盘和辅助滚动。 | 核对短列表、长列表首尾及位置恢复。AppKit 的网格和目录树见[系统滚动条](#系统滚动条)。 |
| 11 [叠片封面 · YilanAlbumCover](../app/Yilan/Views/Components/YilanAlbumCover.swift#L4) | 标题内显示最多三张缩略图。空目录用 `VacantFolder`，悬停或菜单展开时反馈。 | 封面 52 × 34，单片布局 39 × 27，展开和收回分别为 0.20、0.16 秒。点击和读屏均由标题按钮承接。 | 保留缩略图缓存与取消。核对空目录、一至三张、快速切目录。减弱动态时只改变亮度。 |
| 12 [目录树 · SidebarPanel](../app/Yilan/Views/SidebarView.swift#L10) | [SidebarOutline](../app/Yilan/Views/SidebarOutline.swift) 展示当前目录、展开、加载和重试状态。 | 常规行高 32，按深度缩进并为名称留宽。读屏应能识别展开状态和重试原因。 | 保留原生行复用和模型键盘定位。核对箭头只切换展开状态、点名称进入目录、窄栏深层目录可读、失败可重试。 |
| 13 [滑块 · YilanSlider](../app/Yilan/Views/Components/YilanForm.swift#L19) | 有界数值，拖动和键盘共用 `Binding<Double>`。 | 系统决定轨道与滑块大小。隐藏可见标签时显式提供读屏名称。 | 范围、量纲、舍入和保存由外层决定。用[相框](../app/Yilan/Views/FrameEditor.swift)不透明度核对两端、回显与禁用。 |
| 14 [菜单选择器 · YilanMenuPicker](../app/Yilan/Views/Components/YilanChoice.swift#L45) | 只留给系统菜单里的选项，例如屏幕顶上菜单栏的[缩放步长](../app/Yilan/Views/ZoomControl.swift)。界面里的下拉一律用 `YilanDropdown`。 | 系统布局标题和勾选列。内嵌时隐藏重复标题，保留每个选项的可读文字。 | 以选项值区分同名项。核对键盘确认、Esc 取消、外部改值和禁用时的选择。 |
| 15 [进度指示器 · YilanProgress](../app/Yilan/Views/Components/YilanProgress.swift#L4) | 不知道总量时用转圈 `YilanProgress`。知道总量时用进度线 `YilanProgressBar`，例如[短片导出](../app/Yilan/Views/MovieEditor.swift)、[批量进度](../app/Yilan/Views/BatchViews.swift)和相框导出。 | 进度线高 4，宽度由外面定。转圈保留系统尺寸和语义。 | 进度限制在零到总量之间，数值非有限或总量无效时按 0 算。进度线不单独读屏，由外面和任务名读成一句。取消及重试由宿主处理。 |
| 16 [弹窗 · UpdateSheet](../app/Yilan/Views/UpdateViews.swift#L51) | 更新说明使用当前版本、发布内容、运行语言和可用高度。跳过、稍后与前往下载各有独立回调。 | 宽 540，外壳同确认框。标题和操作区固定，长正文可滚动、选取和拷贝。 | 核对短窗、长说明与 Esc。不同任务的确认逻辑见[四种业务弹窗](#四种业务弹窗)。 |
| 17 [文本框 · YilanTextField](../app/Yilan/Views/Components/YilanForm.swift#L4) | 用于[短片文件名](../app/Yilan/Views/MovieEditor.swift)与[相框署名](../app/Yilan/Views/FrameEditor.swift)。原生单行编辑，读写 `Binding<String>`。 | 使用本地化标签。外层决定字体、边距、宽度和可读名称。 | 焦点、校验和提交留在调用处。核对中文组字、选区、粘贴、撤销和禁用。短片名回车只结束编辑。 |
| 18 [更新提醒卡 · UpdateNoticeCard](../app/Yilan/Views/UpdateViews.swift#L5) | 非模态提示。查看说明与关闭分别触发 `onOpen` 和 `onClose`。 | 常规宽 470、两行。窗口宽度小于 760 时收为单行，最大宽 520。关闭键有独立名称。 | 核对窄窗下版本号和两个按钮，关闭后仍可从菜单查看。提醒时机见[更新提示与手动检查](#更新提示与手动检查)。 |
| 19 [照片缩略图 · StackThumbnail](../app/Yilan/Views/Components/YilanAlbumCover.swift#L54) | 确认框单片和叠片封面的共用图像。先读缓存，未命中时显示深色占位并异步加载。 | 叠片里 68 × 46、圆角 7、白边 1.5。确认框左边的单张 84 × 56，细描边。按比例居中裁切，图片作装饰，宿主提供文件名。 | 任务绑定 `MediaItem`。核对横竖图、加载失败和快速换片，旧请求不能覆盖新图。 |
| 20 [品牌字标 · YilanWordmark](../app/Yilan/Views/Components/YilanWordmark.swift#L4) | [欢迎页](../app/Yilan/Views/WelcomeAndDrop.swift)等独立品牌名。简体中文使用模板图，其他语言显示本地化文本。 | 中文图高为 `size`，宽为高度的 2.36 倍。欢迎页使用 22 或 28，读屏名称为「一览」。 | 核对不同语言、字号和前景色。保留图像比例。窗口标题、菜单与句子中的应用名继续用文本。 |
| 21 [标签 · TagCapsule](../app/Yilan/Views/TagViews.swift#L59) | [信息面板](../app/Yilan/Views/InfoPanel.swift#L231)传入含名称和可选颜色的 `FinderTag`。可移除时悬停显示 ×，点击触发一次 `onRemove`。省略回调时只读。 | 胶囊高 22，字号 11.5，色点直径 9，图文间距 6。无色标签保留空心圆和名字。 | [交互示例](design-v1.html#component/20)中可移除、重置，另可用 Tab 聚焦。点击标签名不移除。核对缩略图和信息行只显示最后三个有色标签，最新在左。保持访达色与主题独立。 |

### 按钮的形态与密度

[组件](design-v1.html#components)中「操作按钮」的 15 个示例按用途分成三组。它们复用同一批样式、系统控件和布局组合。网页用示例数据演示常态、悬停、按下、键盘焦点与不可用。业务按钮的用词、可用性和执行结果以调用处为准。

| 分类 | 示例 | 实现选择 |
| --- | --- | --- |
| 操作层级 | 主要操作、次要操作、破坏性操作、轻量文字、行内链接 | 前三项用 `YilanActionStyle` 的角色。轻量文字可用 `YilanItemStyle`。行内链接按语境用系统链接或 `.plain` 按钮。 |
| 控件形态 | 图标按钮、切换按钮、菜单按钮、圆形播放、分离按钮 | 分别对应 `YilanIconButton`、模型持有选中值的按钮、`YilanCompactMenu`、`YilanPlayButton`，以及两个独立按钮共用一块底板。 |
| 返回 | 整页界面左上角 | 用 [YilanBackButton](../app/Yilan/Views/ViewingToolbar.swift#L137)，36 的圆玻璃，整颗能点。看图页和相框页共用，不另写箭头按钮。 |
| 小箭头 | 图形小、旁边还有字的翻页箭头 | `YilanIconButton(diameter: YilanMetrics.smallHit, glyph: 11)`，能点 28 × 28。 |
| 布局场景 | 快捷键提示、确认框按钮、通栏操作、设置小号、快捷键录入 | 通过标签、宽度、`expand` 和预设适配。快捷键提示只负责展示，实际按键另由宿主绑定。 |

先确定点击后要做什么，再选择标签和尺寸。执行一次操作用系统 `Button`。对窗口操作应用 [YilanActionStyle](../app/Yilan/Views/Components/YilanComponents.swift#L132-L193)，同一区域突出一个主要动作。`.primary` 和 `.accent` 共用强调样式，`.secondary` 使用普通系统按钮，`.destructive` 同时传递系统破坏性角色。文字、图文、宽按钮和紧凑按钮都可以沿用这些角色。

#### 窗口操作

相框编辑器右上角用「导出」，确认页用「选择位置」，系统选好文件夹再导出副本。导入签名图、导出、拍摄参数、复原共用 [YilanActionStyle.label](../app/Yilan/Views/Components/YilanComponents.swift#L214)。托盘向上和向下箭头整体上移 0.5 pt，文字、焦点和热区位置不动。

图文按钮用系统 `Label`，由[共享标签样式](../app/Yilan/Views/Components/YilanComponents.swift#L118-L129)分别居中图标与文字。常规 13 pt 字号对应 15 × 15 pt 图标槽、8 pt 图文间距、16 pt 行高。图标槽随字号等比变化，行高取槽高向上取整再加 1 pt。保留原生按下、焦点与默认键反馈。用[导出短片](../app/Yilan/Views/MovieEditor.swift#L269-L281)和选帧按钮对照，检查箭头上伸时，文字和胶囊是否仍与同排按钮对齐。

下表记录布局尺寸。`YilanActionStyle` 按高度指定系统控件规格，低于 26 用 `.small`，26 至不足 32 用 `.regular`，从 32 起用 `.large`。水平内距参数参与计算标签最小宽度，最终可见内距与胶囊由系统绘制。[设置、录入、提示和确认](../app/Yilan/Views/Components/YilanComponents.swift#L212-L239)是同一样式的参数预设。

| 场景 | 布局与标签（pt） | 原生用例 |
| --- | --- | --- |
| 常规文字按钮 | 高 34，最小宽 72，字号 13。同排主次操作等高。 | [取消、使用这一帧](../app/Yilan/Views/VideoStillPicker.swift#L67-L71) |
| 快捷键提示 | 最小宽 146，高 38，紧凑时高 35。文件夹符号字号 16，快捷键字号 11。 | [欢迎页的打开与 ⌘O](../app/Yilan/Views/WelcomeAndDrop.swift#L53-L64)，快捷键提示不重复朗读。 |
| 设置小号与提示 | `.settings()` 和 `.hint(_:)` 默认高 26、字号 12，水平内距参数分别为 13 和 12。设置页另有高 24、字号 11.5 和高 28、字号 12.5 的用法。 | [设置行](../app/Yilan/Views/SettingsView.swift#L223)、[格式操作](../app/Yilan/Views/FormatsPane.swift#L113)、[格式确认](../app/Yilan/Views/FormatsPane.swift#L253-L258)、[提示卡](../app/Yilan/Views/StarBar.swift#L199-L203) |
| 快捷键录入 | `.recording()` 高 22、字号 11.5、水平内距参数 9，用于取消和删键。设置表的[键帽](../app/Yilan/Views/KeyCap.swift#L38-L53)高 22、最小宽 24、圆角 6。 | [录制行](../app/Yilan/Views/ShortcutTable.swift#L349-L384)只给可录入的键帽包一层 `Button`，固定键只展示。 |
| 确认框按钮 | `.confirmation(_:)` 高 32，最小宽 72，左右内距 15，靠右排，间距 8。 | [取消与移到废纸篓](../app/Yilan/Views/DeleteConfirm.swift#L33-L38)跟着文字定宽，分别绑定 Esc 与回车。 |
| 通栏操作 | `expand: true` 填满可用宽度。放映入口高 36，水平内距参数 14。左侧显示动作与数量，右侧显示时长。 | [开始放映、只放照片](../app/Yilan/Views/SlideshowOptionsView.swift#L420-L436)按可播放数量和模型状态禁用。 |

#### 工具与组合

| 形态 | 交互和原生用例 |
| --- | --- |
| 轻量文字 | [跳过这个版本](../app/Yilan/Views/UpdateViews.swift#L111-L121)使用 `YilanItemStyle`，高 32，左右各留 10。[全选本组](../app/Yilan/Views/GridDateHeaders.swift#L97-L110)最小 72 × 28，悬停底圆角 8。 |
| 图标与播放 | [YilanIconButton](../app/Yilan/Views/Components/YilanChoice.swift#L185-L207)默认直径 32、符号字号 15。视频条的按钮直径 27、符号 13，图形自己画，反馈用 `YilanItemStyle`。圆形播放统一用 `YilanPlayButton`，直径 36，用在 [视频](../app/Yilan/Views/VideoControlBar.swift#L171-L177)、[选帧](../app/Yilan/Views/VideoStillPicker.swift#L51-L56)、[放映](../app/Yilan/Views/SlideshowBar.swift#L105-L108)。[放映符号](../app/Yilan/Views/SlideshowBar.swift#L201-L213)槽宽高 16，内部常规高度 14，左右箭头及关闭符号高 11。 |
| 切换 | [试听与静音](../app/Yilan/Views/SlideshowOptionsView.swift#L345-L367)用图文按钮，高 32。标签和选中反馈跟随模型。[循环播放](../app/Yilan/Views/VideoControlBar.swift#L204-L216)用直径 27 的图标键，并向读屏提供开关值。 |
| 菜单入口 | [放映选项](../app/Yilan/Views/SlideshowOptionsView.swift#L160-L187)最小高 32，放映控制条内最小高 36。[紧凑菜单](../app/Yilan/Views/Components/YilanChoice.swift#L268-L278)高 24，圆角 7，字号 12.5，点开的是 `YilanDropdown` 的列表，少于两个选项时禁用。 |
| 工具组与分离按钮 | [详情工具组](../app/Yilan/Views/ViewingToolbar.swift#L402-L425)把特效、相框和直接放映放在一起。[网格](../app/Yilan/Views/ViewingToolbar.swift#L353-L387)将直接放映与放映选项分成两个按钮，选择模式下组内只保留选项。[共用布局](../app/Yilan/Views/TopBarLayout.swift#L208-L229)外高 36、内部按钮高 32，分隔槽宽 13。 |
| 行内链接 | [更新说明](../app/Yilan/Views/UpdateViews.swift#L131-L143)保留正文选取和链接校验。提示条里的“撤销”“打开设置”等操作不用链接，用 `YilanToastAction`。 |

组合控件共用背景，各入口保留自己的动作、热区、焦点和读屏名称。切换时区分当前选中、菜单展开和键盘焦点，参见 [ViewingButton](../app/Yilan/Views/ViewingToolbar.swift#L99-L132)。替换样式时保留系统禁用、按下和键盘行为，默认键与取消键由宿主指定。核对鼠标移出后松开不会提交，键盘确认只触发一次。

### 配套组件

- [YilanCompactMenu、YilanCompactSegments 和 YilanRadioRow](../app/Yilan/Views/Components/YilanChoice.swift) 供紧凑设置行使用。选项与绑定由外层提供。
- [YilanFieldSurface](../app/Yilan/Views/Components/YilanInput.swift) 只管输入底色、边框、焦点和错误反馈。搜索框增加清除和查询行为。[目录命名](../app/Yilan/Views/FolderNameField.swift)保留 AppKit 编辑器，处理全选、组字和焦点恢复。
- [UpdateCheckingChip、ReleaseNotesView](../app/Yilan/Views/UpdateViews.swift) 分别展示手动检查进度和更新说明正文。提醒时机、缓存和用户决定统一交给 [UpdateChecker](../app/Yilan/Update/UpdateChecker.swift)。
- 单片的图片加载归 `StackThumbnail`。标题的展开和叠放归 `YilanAlbumCover`，确认框中所选项的叠放与数量归 [ConfirmStack](../app/Yilan/Views/BatchViews.swift)。

#### [快捷键键帽 · KeyCap](design-v1.html#component/21)

[KeyCap](../app/Yilan/Views/KeyCap.swift#L8) 用一枚键帽展示一组组合键。速查表由 [CatalogKeyCaps](../app/Yilan/Views/CheatSheet.swift#L234) 拼出多种可选按键或范围，设置中的[快捷键行](../app/Yilan/Views/ShortcutTable.swift#L371)负责点击和录入。

![一览原生键帽的常规、自定义、固定、未设置、录入中与警告状态](components/keycaps.png)

```swift
KeyCap(text: "⇧⌘C", style: .normal, minWidth: 24)
```

| 输入 | 约定 |
| --- | --- |
| `text` | 由外层根据当前键盘布局与用户配置生成。上例的组合键只作展示。 |
| `style` | 默认 `.normal`。自定义 `.changed` 用玉青，固定 `.fixed` 与未设置 `.unset` 用虚线，录入中 `.recording` 显示外圈，警告 `.warning` 用黄色。 |
| `hovering` | 默认关闭。只在可以录入的项上由外层传入悬停状态。 |
| `minWidth` | 默认 22 pt，速查动作行与设置表用 24 pt。高 22 pt，连续圆角 6 pt，字号 12 pt，左右内距各 6 pt，录入时各 9 pt。 |

组件只显示当前状态。替换时保留外层的录入、禁用、冲突确认、快捷键分发和读屏名称。核对长组合键、中文键名和英文字母，再检查浅色底、深色底及悬停反馈。

[键帽示例](design-v1.html#component/21)的前六项对应 `KeyCap.Style`。行内提示通过 [KeycapText](../app/Yilan/Views/StarBar.swift#L282) 排版。常用文件夹的只读键位通过 [FavoriteKeyCap](../app/Yilan/Views/FavoriteFoldersSettings.swift#L453) 绘制，最小宽 30 pt。示例中的 ⌥1 只表示键位，目标文件夹和复制或移动的规则由业务模型决定。

### 组件预览索引

组件按名称、Swift 类型或用词检索。按 `/` 聚焦搜索，回车进入首项，Esc 清空。编号从 01 开始，已分享的链接继续使用从 0 开始的索引。

| 目录 | 可操作的示例 | 核对重点 |
| --- | --- | --- |
| 22–23 | [键帽](design-v1.html#component/21) · [侧栏底部操作](design-v1.html#component/22) | 录入、取消与冲突。设置和快捷键同时显示文字或同时只留图标。 |
| 24–30 | [紧凑菜单](design-v1.html#component/23) · [输入框](design-v1.html#component/27) · [更新说明](design-v1.html#component/29) | 短标签、聚焦、禁用和错误。默认排序在初次使用或恢复默认后生效。 |
| 31–37 | [评星](design-v1.html#component/30) · [勾选](design-v1.html#component/31) · [筛选](design-v1.html#component/32) · [轻提示](design-v1.html#component/35) | 选择标记、计数、叠放和操作反馈。 |
| 38–42 | [进度轨道](design-v1.html#component/37) · [音量](design-v1.html#component/38) · [倍速](design-v1.html#component/39) · [播放图标](design-v1.html#component/41) | 进度拖动与调整音量互相独立。按钮图形和热区分别测量。 |
| 43–47 | [翻页](design-v1.html#component/42) · [视图切换](design-v1.html#component/43) · [缩放](design-v1.html#component/44) · [工具按钮](design-v1.html#component/45) · [目录封面](design-v1.html#component/46) | 纯图标反馈层用圆形，按短边居中，保留宿主原有热区。 |
| 48–52 | [缩略图尺寸](design-v1.html#component/47) · [计数](design-v1.html#component/48) · [日期](design-v1.html#component/50) · [标签反馈](design-v1.html#component/51) | [网格区块](design-v1.html#grid)内切目录沿用排序、分组及方向。恢复默认排序保留分组。 |
| 53–55 | [旋钮](design-v1.html#component/52) · [样式架](design-v1.html#component/53) · [色样](design-v1.html#component/54) | 外圈顺时针增大，中心微调，双击回到 100%。切组保留该组选择。 |
| 56–60 | [信息面板](design-v1.html#component/55) · [底片定位](design-v1.html#component/56) · [批量进度](design-v1.html#component/57) · [空状态与错误](design-v1.html#component/58) · [放映选单](design-v1.html#component/59) | 放映中开关信息不挪动画面。找回按钮与照片同轴。停止与取消各只触发一次。 |
| 66–71 | [下拉](design-v1.html#component/65) · [分隔线](design-v1.html#component/66) · [小标签](design-v1.html#component/67) · [文字链接按钮](design-v1.html#component/68) · [圆形播放键](design-v1.html#component/69) · [行内提示](design-v1.html#component/70) | 下拉的方向键、Esc、右边对齐和放不下时往上开。出错和提醒都带图标。 |

新增组件在 [registry.js](components/registry.js) 约定的字段中提供文档、预览、源码与测试，按顺序追加到 [component-gallery.js](component-gallery.js)。运行 `node scripts/test-design.cjs` 核对公共组件目录与链接。多组件协同完成的操作归入区块。窗口、私有绘制细节、事件桥接和模型内部类型不单列。

### 画廊与试样

[组件手册](design-v1.html#components)用示例数据演示各个组件的状态和入口，可核对布局、文案和操作顺序。模拟检查、下载、建目录、删除和改快捷键均不执行真实业务。示例中的窗口尺寸、按键与焦点效果用于设计对照，系统行为以原生宿主为准。

在 Xcode 打开 [YilanCatalog.swift](../app/Yilan/Views/Components/YilanCatalog.swift) 的「一览 · 原生组件」预览。画廊仅在 `DEBUG` 编译，使用内存数据和绘制的风景。可以搜索、切换分段、选片、逐帧预览和切换显示选项。画廊操作不读取媒体库，也不验证真实解码、写文件或系统剪贴板。

### 颜色和状态

配色、状态组合与对比度见[设计 Token 规范](design-tokens.md)。组件按用途引用 [YilanColor](../app/Yilan/Views/Components/YilanColor.swift)。玉青是默认强调色。系统控件及线性进度取 `control`，底片和网格的常驻选中框取 `selectionRing`，键盘焦点取 `focus`，文字链接取 `link`。键盘高亮行使用深玉青 `highlightFill` 与浅色文字。即使当前选择不变，焦点也可以移到其他控件。

打开[玉青示例](design-v1.html#components)或[系统对照](design-v1.html?theme=system#components)检查相同的组件。对照模式仅改变网页的控件强调色、焦点与选中框，不修改系统偏好、标签颜色或照片内容。

旧页面仍可通过 [Look](../app/Yilan/Views/Look.swift) 和 [Theme](../app/Yilan/Views/Theme.swift) 取色。素材本身的色彩、视频背景和相框效果不跟随主操作配色。改色后执行 [YilanColorTests](../app/YilanTests/YilanColorTests.swift)，同时在活跃窗口、非活跃窗口和增强对比度下看实物。

## 业务组件

总览的三键组展示通用的 32 pt 图标按钮。核对[放映条中段](design-v1.html#effect/Look.shadowBar)时，底板高 51 pt，主播放键直径 36 pt，使用玉青底和墨绿符号，增强对比度时改用瓷白底。[底片选中框](design-v1.html#effect/Look.thumbSelected)在普通浏览中随当前照片放大，放映时每张底片都为 67 × 45 pt，切换不会推动控制条。

| 修改目标 | 从这里看起 | 替换时保留 |
| --- | --- | --- |
| 顶栏和空间分配 | [RootView+TitleBar](../app/Yilan/Views/RootView+TitleBar.swift)、[ViewingToolbar](../app/Yilan/Views/ViewingToolbar.swift)、[TopBarLayout](../app/Yilan/Views/TopBarLayout.swift) | `ViewingToolbarLayout` 决定可用宽度与显示形式。核对侧栏展开、窄窗、长文件名和纯目录状态。 |
| 目录与网格 | [SidebarOutline](../app/Yilan/Views/SidebarOutline.swift)、[GridCollection](../app/Yilan/Views/GridView.swift)、[ArrangementMenu](../app/Yilan/Views/ArrangementMenu.swift) | 原生树和网格管理复用、键盘移动及滚动定位。排序和分组通过模型方法写回，日期跳转使用组内首项。 |
| 放映与缩略图 | [SlideshowOptionsView](../app/Yilan/Views/SlideshowOptionsView.swift)、[SlideshowBar](../app/Yilan/Views/SlideshowBar.swift)、[RootView+Stage](../app/Yilan/Views/RootView+Stage.swift) | `PresentationChoice` 复用放映前和放映中的选项。`PresentationMenu` 校验本次打开记录，防止旧回调改动新会话。底片显隐只作用于本次放映，布局和滚轮命中由 `StageLayout` 与 `StageZones` 协调。 |
| 取帧、相框与短片 | [VideoStillPicker](../app/Yilan/Views/VideoStillPicker.swift)、[FrameEditor](../app/Yilan/Views/FrameEditor.swift)、[MovieEditor](../app/Yilan/Views/MovieEditor.swift) | 选帧有独立播放器，避免改变浏览进度。短片编辑状态由 [MovieSession](../app/Yilan/Model/MovieSession.swift) 持有。检查输出时沿 [MoviePlan](../app/Yilan/Model/MoviePlan.swift)、[MovieRenderer](../app/Yilan/Imaging/MovieRenderer.swift)、[MovieExporter](../app/Yilan/Export/MovieExporter.swift) 追踪。 |

### 更新提示与手动检查

[UpdateChecker](../app/Yilan/Update/UpdateChecker.swift) 管理提醒状态。[主舞台](../app/Yilan/Views/RootView+Stage.swift)显示卡片与检查进度，[主窗口](../app/Yilan/Views/RootView.swift)在 `sheetRelease` 有值时展示更新说明。

1. **自动检查**。开启后，启动检查距上次成功不足 1 小时便复用缓存。检查开始后 10 秒内发现可提醒的新版本时显示卡片。有快捷键升级提示时顺延，已有其他提示卡时让其优先。结果来得晚或常开期间的后台检查发现新版时，只显示「更多」小点和菜单入口。
2. **收起或查看**。点 × 或等待约 8 秒，卡片收为小点。点卡片上的「查看更新说明」、窄窗中的「更新说明」或菜单中的新版本入口，收起卡片，打开同一个更新弹窗。关闭自动检查会停掉后台检查并隐藏卡片和小点。
3. **手动检查**。从[一览菜单](../app/Yilan/App/YilanApp.swift)的「检查更新…」或[设置 › 通用](../app/Yilan/Views/SettingsView.swift)的「立即检查」调用 `checkNow()`，关闭自动检查后仍可用。检查中显示进度并禁用重复请求。发现新版直接打开说明，即使此前跳过该版本。已是最新或检查失败时分别提示结果，只有成功才更新「上次检查」。
4. **处理版本**。「稍后」或 Esc 关闭弹窗并收起小点，本次运行内不再主动提醒同一版本。「跳过这个版本」保存版本号，后续自动检查略过它。「前往下载」在浏览器打开发行页，再按「稍后」处理，应用内不安装更新。

### 四种业务弹窗

手册将四种场景放在「弹窗」条目下。原生实现分别保留各自的模型、动作和键盘处理。遮罩拦截点按，点击空白处不提交也不关闭。验收时检查 Esc 和回车归属，确保底层文件操作不会同时触发。

| 场景与视图 | 调用与操作 | 重点核对 |
| --- | --- | --- |
| [更新说明 · UpdateSheet](../app/Yilan/Views/UpdateViews.swift#L51) | [ReleaseNotes](../app/Yilan/Update/ReleaseNotes.swift) 按语言选取正文，只允许 HTTP 和 HTTPS 链接。三个版本动作见上节。 | 顶部留 40，最大高度取 620 和窗口高减 80 的较小值。正文可独立滚动到底，短窗仍看得到操作区。[键盘分发](../app/Yilan/Model/BrowserModel+Keys.swift)处理 Esc。 |
| [新建文件夹 · NewFolderDialog](../app/Yilan/Views/NewFolderDialog.swift#L7) | 普通新建与用所选项新建共用[目录模型](../app/Yilan/Model/BrowserModel+NewFolder.swift)。回车提交，Esc 取消，组字期间先交给输入法。 | 核对名称错误、目标位置、受保护项和提交中禁用。系统拒绝创建时另显示失败提示，回车或 Esc 收起提示。 |
| [移到废纸篓 · DeleteConfirm](../app/Yilan/Views/DeleteConfirm.swift#L5) | 回车确认，Esc 取消。[删除模型](../app/Yilan/Model/BrowserModel+Trash.swift)只在确认后保存「不再询问」。 | 核对缩略图、文件名、配对文件和附带文件说明。取消后文件与偏好保持不变。批量删除使用[批量确认视图](../app/Yilan/Views/BatchViews.swift)。 |
| [快捷键冲突 · ShortcutDialog](../app/Yilan/Views/ShortcutTable.swift#L572) | 在[设置窗口](../app/Yilan/Views/ShortcutsPane.swift)内显示。回车确认，Esc 取消并结束录制。[ShortcutRecorder](../app/Yilan/Model/ShortcutRecorder.swift)负责保存。 | 核对改用新键、逐项恢复和全部恢复。逐项恢复有多个冲突时，最后一次确认才写回，中途取消保留原映射。 |

### 排序与目录定位

- [排序与分组](../app/Yilan/Views/ArrangementMenu.swift)先选分组，再选组内排序，两边互不影响。分组后才显示分组日期和分组顺序，日期下面有一句说明。换排序时每组里的内容不变。组标题写明用的日期，如“昨天 · 添加 · 5”。分组后工具栏按钮写“按远近”“按日”等。[试用网格与分组](design-v1.html#grid)。
- 添加时间取项目进入当前目录的时间，创建时间取项目自身的创建日期。缺所选日期的归“日期未知”，两种顺序都在最后。切换目录或重开应用保留上次选择。恢复默认排序保留分组。
- 侧栏自上而下是查找、打开文件夹、最近打开和目录树。正在看的目录滚出视野时，目录树边上才浮出[「回到 名称」](../app/Yilan/Views/SidebarBranchCells.swift)，样式同底片栏的找回键。当前目录用玉青底和粗体标识。只展开另一个分支时，当前目录保持选中。[试用面板与目录](design-v1.html#sidebar)。

### 系统滚动条

- SwiftUI 中用 `YilanScrollView { … }`。需要外部定位时传 `position: $position`，绑定类型为 `ScrollPosition`。紧凑尺寸仅用于滚动容器，内容保持外层的控件尺寸。
- 目录树和网格创建时调用 `YilanScroller.configure(_:preference:)`。SwiftUI 在内容背景中定位最近的 `NSScrollView`。两者通过 `YilanScroller.compact(_:preference:systemVisibility:)` 设置已有纵向滑块的样式与尺寸。
- `YilanVerticalScroller` 只裁剪系统绘制的滑块和轨道。常态可见宽度 3 pt，悬停或拖动时最多 5 pt，系统增强对比度时保留原宽。命中范围、列宽、滚轮、触控板、拖动和淡出仍由 AppKit 处理。滑块靠系统滑块的外侧画，悬停时外侧不动，只向内变粗。设计预览用 10 px 热区，常态显示 3 px，悬停与拖动显示 5 px，外侧都留 2 px。
- 列表离面板边还有内边距时传 `YilanScrollView(edge: 内边距)`，目录树用 `YilanScroller.extend(_:edge:)`。滚动区伸进这段边距，滑块贴着面板的边，内容宽度不变，不压文字和选中行。侧栏拖宽热区里 2 外 8，给滑块让位。
- 接着鼠标时系统先按常驻滚动条的宽度排版。换成悬浮样式后，组件会让内容重新占满，右侧不留空条。
- 「始终」使用占宽的 `.legacy`。默认、自动和「滚动时」优先使用不占列的 `.overlay`，避免接入鼠标后挤窄内容。SwiftUI 宿主显式指定 `.visible` 时，自动模式跟随系统样式。指定 `.hidden` 或 `.never` 时不主动开启滑块。切换偏好、接入鼠标或恢复显示后重新检查内容宽度和末行操作。
- 不传位置时保留 `ScrollViewReader` 的跳转能力。禁用滚动向内容传递。横向底片保留独立的拖放、居中和滚动定位。
- 排序菜单把标题和关闭键放在滚动区之外。`ViewThatFits(in: .vertical)` 先尝试完整展示选项，高度不足时才使用滚动容器。避免叠加第二条滚动条或始终给右边预留空列。
- [放映选项](../app/Yilan/Views/SlideshowOptionsView.swift)的 `PresentationChoices.Layout` 按整行计算列表高度。照片配声等带说明的选项能完整放下 6 行（每行 48，含间距共 298），普通选项能放下 8 行（每行 34，含间距共 286）。行间留 2，末行下方不再加间距。内容实际超高才滚动，方向键移动时高亮项始终可见。

### 原片与特效共用视频层

[RootView+Stage](../app/Yilan/Views/RootView+Stage.swift) 在[原片舞台](../app/Yilan/Stage/ImageStageView.swift)与[特效舞台](../app/Yilan/Views/ViewingEffects.swift)之间移交同一个 `model.video.layer`。更换取景窗时遵循三条约束。

1. 当前媒体、播放项和显示项一致时，仅让当前展位通过 [effectVideoLayer(for:)](../app/Yilan/Views/EffectVideo.swift) 取得活动层。侧片、倒影和旧展位使用静态画面。切换特效时保留播放器、进度和声音。
2. [EffectVideoOwner 和 EffectVideoHost](../app/Yilan/Views/EffectVideo.swift) 校验归属。旧宿主只移除自己仍持有的图层，避免快速切换时把新画面拆走。
3. [EffectPhoto.mounted](../app/Yilan/Views/EffectMount.swift) 按旋转后的比例适配。同步检查 `videoRect(in:effect:)` 的命中区域，留白和装饰不能触发播放。鼠标、滚轮仍由原片舞台处理。

## 替换与验证

优先保留 SwiftUI 或 AppKit 的标准控件、辅助功能和键盘语义。需要定制时，先在组件内部调整样式与布局，维持调用处的绑定类型、动作次数、焦点和禁用行为。只有业务需要独立处理的部分才留在专用视图，例如放映菜单的暂停恢复、视频进度拖动，以及圆形播放键的标签与命中范围。

以排序菜单为例，替换分段外观只需改 `YilanSegments`。下面的调用让模型继续负责改变分组和刷新网格。

```swift
YilanSegments(
    String(localized: "arrangement.groupBy", defaultValue: "分组"),
    options: DateGrouping.allCases,
    selection: Binding(
        get: { model.dateGrouping },
        set: { model.applyDateGrouping($0) }
    ),
    minimumHeight: 0
) { $0.title }
```

用同一调用点验证两套实现，尤其检查以下情况。

1. 首次显示、重排或从外部更新选中值，组件只读取绑定。标题相同的选项依然能按值区分。可选值中的 `nil` 也能被选中。
2. 用户切换到新值，只写回一次。禁用时不写入。把数据刷新和持久化留给上面的 `set`，避免在组件里重复触发。
3. 分别量文本、图标、带标题和紧凑版的实际尺寸。保持原有对齐和热区，再检查方向键、Tab、读屏名称与选中提示。

[组件边界测试](../app/YilanTests/YilanComponentsTests.swift) 会检查业务视图是否直接新建常见输入、选择、进度和纵向滚动控件。这个检查覆盖常见写法，实际行为仍需绑定、布局和交互测试。

文字由调用处本地化，新增应用文案维护在 [Localizable.xcstrings](../app/Yilan/Resources/Localizable.xcstrings)。`ViewerReduceMotion` 合并系统与应用选择，`ViewerContrast` 提供增强对比、减少透明度和不单靠颜色区分的判断。

在仓库根目录运行相关测试。增删源文件或改工程配置后，先执行 `(cd app && xcodegen generate)`。

```sh
scripts/yilan test -only-testing:YilanTests/YilanComponentsTests \
  -only-testing:YilanTests/YilanColorTests \
  -only-testing:YilanTests/YilanInputTests \
  -only-testing:YilanTests/YilanDialogTests \
  -only-testing:YilanTests/YilanProgressTests \
  -only-testing:YilanTests/YilanScrollTests

scripts/yilan test -only-testing:YilanTests/SlideshowBarTests \
  -only-testing:YilanTests/VideoControlBarTests \
  -only-testing:YilanTests/VideoEffectTests
```

按改动补跑 [业务测试](../app/YilanTests)。顶栏与排序可选 `ViewingToolbarLayoutTests`、`SortModelTests`、`MediaDateGroupingTests`。取帧和输出可选 `FrameGrabberTests`、`FrameCompositionTests`、`MovieSessionTests`、`MovieRendererTests`、`MovieExporterTests`。

更新流程的 [UpdateCheckerTests.swift](../app/YilanTests/UpdateCheckerTests.swift) 包含 `ReleaseClientTests`、`ReleaseNotesTests` 和 `UpdatePolicyTests` 三组。其他弹窗可选 `NewFolderTests`、`NewFolderWithSelectionTests`、`DeleteNeighborTests`、`ShortcutRecorderTests`。集成后运行 `scripts/yilan test`，分别记录失败和跳过项。

核对[短片导出](../app/Yilan/Views/MovieEditor.swift#L300-L315)时，点「导出短片…」在系统保存面板选择目的地。成功后点「在访达中显示」，应[先关闭成功页再显示成片](../app/Yilan/Model/MovieSession.swift#L299-L304)。成功页收到同一成片的外部打开请求也可关闭，编辑、写入及失败状态继续保护草稿。重新打开后遵循视频自动播放偏好。

最后在实际窗口核对中英文、宽窄窗、明暗外观、悬停和禁用、键盘焦点与 VoiceOver。媒体相关改动再用横竖视频快速切换特效、拖动进度、暂停恢复和退出放映，确认没有双重声音、黑帧或错位命中。涉及导出时，打开生成的文件检查画面与声音。
