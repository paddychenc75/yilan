# 一览设计 Token 规范

[设计语言](design-v1.html#language) · [组件](design-v1.html#components) · [全部常量](design-v1.html#all) · [组件输入、输出与替换约定](components.md) · [源数据](design-tokens-data.js)

同一用途在 SwiftUI、AppKit 与交互稿中用同一个名字。修改品牌或交互反馈时，先确认它作用于哪种状态和哪块表面，再调整对应的值。组件只读取用途，业务视图只传入数据、操作和角色。

## 从哪一层取值

| 层次 | 定义与职责 | 示例 |
| --- | --- | --- |
| 基础值 | [YilanColor.Palette](../app/Yilan/Views/Components/YilanColor.swift) 内部维护色相，按 sRGB 解释。设计稿可展示原色，业务视图不访问私有色板。 | jade、ink、porcelain |
| 语义与尺寸 | [YilanColor](../app/Yilan/Views/Components/YilanColor.swift) 定义颜色角色。[YilanMetrics](../app/Yilan/Views/Components/YilanComponents.swift) 定义公共尺寸。相同数值可以有不同用途。 | actionPrimary、selectionLabel、fieldRadius |
| 组件 | [基础组件](../app/Yilan/Views/Components) 根据可用性、窗口和辅助功能选择颜色及尺寸，对外保留原有值、绑定和动作。 | YilanActionStyle(.primary)、YilanSearchField |
| 现有场景与特效 | [Theme](../app/Yilan/Views/Theme.swift)、[Look](../app/Yilan/Views/Look.swift) 及其扩展仍有布局、文字、材质、动画和影像专用值。改动前核对实际调用点。 | Theme.Brand、Look.segmentSpring |

离线清单目前收录这四个命名空间里的 **347 个非私有静态常量或属性**。其中 YilanColor 有 20 个颜色角色和 1 个透明度，YilanMetrics 有 25 项，Theme 有 29 项，Look 含扩展共 272 项。该清单不统计页面内的局部字面量、私有别名、带参数的方法或运行时计算结果。复杂样式查 Swift 表达式和来源。旧场景常量出现在清单中不代表它适用于新控件。

## 深色界面的 20 个颜色角色

| Swift 名称（YilanColor） | 值 | 使用位置 |
| --- | --- | --- |
| surfaceCanvas | `#151718` | 主画布底 |
| surfaceSidebar | `#202425` | 侧栏底，列表反馈的核对底色 |
| textPrimary | `#F1F4F2` | 标题、正文 |
| textSecondary | `#C3C9C9` | 次要文字、说明 |
| actionPrimary | `#90D9C4` | 活跃窗口中的主操作 |
| actionPrimaryHighContrast | `#ECF2EF` | 增强对比下的主操作 |
| onPrimary | `#12201D` | 主操作的图标与文字 |
| onPrimaryHint | `#12201D` × 76% | 快捷键，透明度取 hintOpacity |
| actionDestructive | `#B43736` | 破坏性操作，配白字 |
| hover | 白 × 8% | 透明底上的悬停 |
| hoverOnFill | 白 × 16% | 已有填充的控件悬停 |
| pressed | 白 × 20% | 按下反馈 |
| selection | 玉青 × 17% | 当前选中行的底色 |
| selectionHover | 玉青 × 23% | 支持选中悬停的行，直接替换选中底 |
| selectionLabel | `#90D9C4` | 当前选择的标记和文字 |
| selectionRing | `#90D9C4` | 底片和网格的常驻选中框、框选边缘 |
| focus | `#90D9C4` | 键盘焦点，随响应者移动 |
| control | `#90D9C4` | 开关、勾选、分段、单选、滑块和进度 |
| link | `#90D9C4` | 正文中的文字链接 |
| highlightFill | `#205C50` | 键盘定位行与菜单高亮背景，搭配浅色文字 |

### 控件强调色的边界

[默认玉青](design-v1.html#colors)将控件和进度统一为 `control`。焦点表示下一次键盘动作的位置，可以与当前选择分离。窗口失活和控件禁用时保留平台反馈。网页中的[系统对照](design-v1.html?theme=system#colors)使用浏览器系统色模拟控件、焦点和选中框。主按钮、色样、源码和访达标签保留原色。切换结果写入当前网址，刷新后保留，不修改系统偏好或已安装应用。

照片和视频像素、导出内容、特效内部光色、文件标签与评分图形各有语义。改界面主题时先区分内容与控件。播放和短片生成的进度填充需在亮暗背景上分别核对。底片和网格都取 `selectionRing`。底片描边与留白各 2 pt，网格各 2.5 pt。

### 状态与对比度

- `YilanControlState` 的优先级为禁用、按下、选中、悬停、常态。一次只绘制一层反馈。工具组里只有指针下的操作变化，焦点环独立绘制，不挤占布局。
- 核对透明色时先在实际底色上做 sRGB 合成，再将 RGB 通道线性化计算相对亮度。普通文字对比度至少 4.5∶1。主操作墨绿字在玉青底约 10.33∶1，快捷键约 5.72∶1，瓷白底墨绿字约 14.81∶1。玉青文字在侧栏的选中底约 6.41∶1。
- 降低透明度时采用实色衬底。增强对比时复核焦点、细轮廓和文字。选中还需勾选、位置或状态描述。浅色画面、深色画面、失焦窗口都要能读出状态。
- 浏览器演示使用 CSS 同名变量。系统色以动态标识保留。浏览器和 macOS 对同一输入色的合成可能不同，交付前以有焦点的原生窗口为准。

## 文字层级与行距

原生单位为 pt。默认缩放下，交互稿用 1 CSS px 对应 1 pt。2× 图的物理像素除以二后再比较。浏览器排版和连续圆角只能近似原生效果。

下表列出现有用法。没有前缀的名称来自 `YilanMetrics`，其中四个文字尺寸只约定字号，字重由组件选择。标注「局部」的值仅在相应页面使用，方便评审时比较。

| 用途 | 字号 / pt | 系统字重 | 来源 |
| --- | ---: | --- | --- |
| 拖入提示标题 | 20 | 半粗 | [拖入遮罩](../app/Yilan/Views/WelcomeAndDrop.swift#L118) · 局部 |
| 更新标题 | 17 | 半粗 | [更新说明](../app/Yilan/Views/UpdateViews.swift#L86) · 局部 |
| 目录标题 | 16 或 14 | 半粗 | [浏览顶栏](../app/Yilan/Views/ViewingToolbar.swift#L169) · 单行 16，并列文件信息时 14，局部 |
| 删除确认标题 | 14 | 半粗 | [删除确认](../app/Yilan/Views/DeleteConfirm.swift#L30) · 局部 |
| 正文 | 13 | 常规 | [更新正文](../app/Yilan/Views/UpdateViews.swift#L189) · 局部 |
| 操作按钮 | 13 | 中等 | `labelSize` · [操作按钮](../app/Yilan/Views/Components/YilanComponents.swift) |
| 设置查找、小菜单 | 12.5 | 常规 | `compactLabelSize` · [查找](../app/Yilan/Views/Components/YilanInput.swift) |
| 设置和提示按钮 | 12 | 中等 | `smallLabelSize` · [操作按钮](../app/Yilan/Views/Components/YilanComponents.swift) |
| 视频当前与总时长 | 12 | 中等，等宽数字 | `Look.videoTime` · [视频控制栏](../app/Yilan/Views/VideoControlBar.swift#L186) |
| 单选项说明、快捷键录入 | 11.5 | 说明常规，录入中等 | `captionSize` · [单选项](../app/Yilan/Views/Components/YilanChoice.swift) |

### 换行与截断建议

- 浏览标题单行显示，长目录名中间省略，保留首尾以区分相近名称。确认框标题可换行。[删除确认](../app/Yilan/Views/DeleteConfirm.swift#L31)最多三行，中间省略，额外行距为 14 × 0.4，即 5.6 pt。
- 正文用 13 pt 常规字重，先让文字自然换行，保留完整语义。短说明可选 11.5–12 pt。额外行距指自然行高之外的 `.lineSpacing`。[轻提示](../app/Yilan/Views/StateCards.swift#L392)加 2 pt，[更新正文](../app/Yilan/Views/UpdateViews.swift#L190)加 3 pt，[删除说明](../app/Yilan/Views/DeleteConfirm.swift#L40)加 6.6 pt。这些都是局部取值。
- 按钮文字保持单行，长文案优先扩宽。[操作按钮](../app/Yilan/Views/Components/YilanComponents.swift#L128)允许在空间不足时缩至 88%。分钟、秒数等动态数字使用等宽数字，预留完整时间的宽度，避免连续刷新带动相邻控件跳动。

## 圆角、轮廓与热区

| YilanMetrics | pt | 使用位置 |
| --- | ---: | --- |
| compactMenuRadius | 7 | 紧凑菜单连续圆角 |
| thumbnailRadius | 7 | [叠片缩略图](../app/Yilan/Views/Components/YilanAlbumCover.swift#L59)在 68 × 46 pt 原始尺寸下的圆角 |
| fieldRadius | 9 | 输入框圆角 |
| choiceRadius | 10 | 勾选行反馈层圆角 |
| panelRadius | 22 | 公共浮层圆角。[信息面板](../app/Yilan/Views/InfoPanel.swift#L73)独立使用 `Look.panelRadius` 18 pt |
| fieldFocusWidth | 3 | [输入表面](../app/Yilan/Views/Components/YilanInput.swift#L174)的外焦点环宽度，向外绘制 |
| row | 32 | 常规行高、图标按钮默认圆形命中直径 |
| iconSize | 15 | 图标按钮默认符号尺寸 |
| itemInset | 2 | 默认反馈底色内缩量，命中范围不变 |
| action | 34 | 常规操作按钮的布局高度 |
| actionWidth | 72 | 常规操作按钮的最小宽度，长文案可扩展 |

[放映控件](../app/Yilan/Views/SlideshowBar.swift#L208-L245)高度 `playbackHeight` 为 36 pt。符号放在 16 pt 的 `playbackIconSlot` 内等比缩放，常规高度 `playbackGlyph` 为 14 pt，关闭和左右箭头按局部值取 11 pt。

核对时分开测量布局边界、可点击区域、反馈轮廓和符号。[图标按钮](../app/Yilan/Views/Components/YilanChoice.swift#L104)默认在直径 32 pt 的圆里居中绘制 15 pt 符号，反馈层四周内缩 2 pt。系统操作按钮的填色轮廓随平台和控件尺寸变化。网页用 28 pt 胶囊示意常规按钮，Swift 中没有固定这一填色高度。

[大图翻页键](design-v1.html#motion/Look.pagerFadeIn)由 [NavArrow](../app/Yilan/Views/NavArrow.swift) 绘制。直径 `Look.pagerSize` 为 44 pt，图标框 `pagerArrowSize` 为 20 pt，符号字号 `pagerSymbolPointSize` 为 17 pt。箭头垂直居中，仅沿水平方向各向外偏移 1 pt。靠近边缘的 80 pt 范围只触发显隐。按下时内层缩放至 0.92，点击范围保持不变。减弱动态时取消按压缩放，保留明暗反馈。首尾禁用无法前进的方向。

## 间距与分组节奏

按相邻元素的布局边界测量。优先复用同种控件的间距，别把不同用途的等值间距绑定在一起。

| 关系 | 建议及现有场景 | 来源 |
| --- | --- | --- |
| 控件内部 | 搜索图文相隔 6 pt，左右各留 9 pt。 | `fieldGap`、`fieldInset` · [搜索框](../app/Yilan/Views/Components/YilanInput.swift) |
| 控件内部 | 勾选行图文相隔 10 pt，左右各留 10 pt。单选项也采用相同图文间距。 | `choiceGap`、`choiceInset` · [选项](../app/Yilan/Views/Components/YilanChoice.swift) |
| 相邻操作 | 并排的排序菜单相隔 8 pt，确认和取消按钮相隔 10 pt。保留两个独立热区。 | [设置](../app/Yilan/Views/SettingsView.swift#L276)、[删除确认](../app/Yilan/Views/DeleteConfirm.swift#L50) · 局部 |
| 分组 | 标题和对应说明靠近，下一组之前留出更大空白。[欢迎页](../app/Yilan/Views/WelcomeAndDrop.swift#L52)标题下留 12 pt，紧凑时 10 pt。最近记录上方留 26 pt，紧凑时 16 pt。 | [最近记录](../app/Yilan/Views/WelcomeAndDrop.swift#L75) · 局部 |
| 窗口边缘 | 翻页键离浏览区边缘 16 pt，全屏时留 24 pt。滚动条由系统决定，核对[滚动条与内容定位](components.md#系统滚动条)。 | [浏览区](../app/Yilan/Views/RootView+Stage.swift#L783) · `Look.edgeInset`，全屏值为局部 |

## 动效

原生 `TimeInterval` 按秒定义，时长图将秒数乘以 1000 后以毫秒标识。重播示意仅比较时长。核对实际动效时还要看曲线、中断状态和减弱动态设置。

| YilanMetrics | 秒 | 毫秒 | 适用范围 |
| --- | ---: | ---: | --- |
| feedbackDuration | 0.12 | 120 | [交互反馈](../app/Yilan/Views/Components/YilanComponents.swift)中的悬停与选择渐变。按下、禁用或减弱动态时不播放过渡 |
| coverExpandDuration | 0.20 | 200 | [叠片](../app/Yilan/Views/Components/YilanAlbumCover.swift)悬停或菜单打开时展开 |
| coverCollapseDuration | 0.16 | 160 | 退出悬停并关闭菜单时收回。减弱动态时保留静态亮度反馈 |

[环境光](../app/Yilan/Views/RootView+Stage.swift#L1136)的 `Look.ambientFade` 为 0.5 秒，减弱动态时 `Look.ambientFadeReduced` 为 0.15 秒。分段控件的 `Look.segmentSpring` 响应为 0.32 秒、阻尼比 0.78，响应参数不能当作固定结束时间。`Look.segmentText` 与 `Look.segmentReduced` 的时长分别为 0.20、0.15 秒。快速换项和退出浮层后检查是否遗留过渡或计时器。

## 新增、替换和验收

1. 先在清单按用途搜索。能沿用已有角色就直接引用。新增角色用小驼峰，以用途开头、状态结尾，例如 selectionHover。区分状态，避免以色号、某个页面或临时版本命名。
2. 先更新 Swift 定义和对应测试，再同步交互稿。改公共名称前先提供转接并迁移引用。组件接口、动作次数、键盘与辅助功能的核对方法见[组件指南](components.md)。
3. 在仓库根目录重新生成清单和[组件样式](components/tokens.css)，检查差异。组件预览通过基础样式直接载入 20 个颜色角色和 25 个尺寸、字号与时长。焦点色取自 `focus`。生成器仅解析受支持的静态表达式，遇到复杂表达式保留源码。不得把估算颜色写回 Swift。

```sh
python3 scripts/design-tokens.py
python3 scripts/design-tokens.py --check
scripts/yilan test -only-testing:YilanTests/YilanColorTests -only-testing:YilanTests/YilanComponentsTests
```

4. 核对面板中的数值、透明度、动态色和源文件位置，记录修改前后的组件状态。检查常态、悬停、按下、选中、焦点、禁用、窗口失活与辅助功能。清单同步检查不替代[颜色测试](../app/YilanTests/YilanColorTests.swift)与真机检查。

浏览器回归需要 Chrome 和可由 Node 加载的 `playwright-core`。运行 `node scripts/test-design.cjs`，核对默认玉青、系统对照、刷新后状态、两种主题下的控件实际尺寸、图标按钮五态、标签移除与重置、翻页键及其与音量示例的状态隔离。
