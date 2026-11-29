# 一览 Yilan

**简体中文** | [English](README.md)

<p align="center"><img src="docs/yilan-icon.svg" width="128" alt="一览 Yilan 图标"></p>

**一览（Yilan）** 是一款 macOS 看图和看视频的小工具：打开一张图或一个视频，就能在底部缩略图栏里翻看整个文件夹，方向键秒切，RAW 也能秒开。

## 界面预览

<p align="center"><img src="docs/screenshots/zh-browse.jpg" width="820" alt="带缩略图栏的文件夹浏览"></p>

<p align="center"><img src="docs/screenshots/zh-grid.jpg" width="820" alt="图标视图，选中了几张照片"></p>

<table>
  <tr>
    <td><img src="docs/screenshots/zh-info.jpg" alt="带 EXIF 的信息面板"></td>
    <td><img src="docs/screenshots/zh-video.jpg" alt="带控制条的视频播放"></td>
  </tr>
</table>

## 功能

- 打开一张图或视频，自动列出同文件夹里所有支持的图片和视频，按文件名自然排序
- 顶部切换「全部 / 只看图片 / 只看视频」，显示各类数量
- 底部悬浮缩略图栏，上千个文件也流畅；缩略图在后台生成并缓存
- 预加载前后几张，方向键、滚轮、箭头、点击缩略图都能切换
- 支持 JPEG、PNG、WebP、HEIC/HEIF、GIF（动图）、SVG、TIFF、BMP，以及各品牌相机 RAW（先显示内嵌预览，再后台解码高清版）
- 支持 MP4、M4V、MOV（含 iPhone 的 HEVC 视频）播放，有悬浮控制条
- 缩放、拖动、双击在「适应窗口」和「实际大小」之间切换，旋转
- v0.2 新增：信息面板（按 I，文件信息和 EXIF 拍摄信息）、移到废纸篓并可 ⌘Z 撤销、全屏（按 F）、文件夹变化自动同步（新文件带高亮）、按设计稿分组的快捷键设置页
- v0.3 新增：评星（按 1 到 5，记在照片旁的 `.xmp` 小文件里，不改照片）、按星级和格式筛选（⌘F）、基本编辑（按 E：裁切、旋转、调整分辨率，默认另存副本）、保存旋转、顶部缩放控件、新版本提醒、在设置里设为默认打开方式
- v0.5 新增：图标视图（按 G，缩略图铺满窗口，类似访达）、多选和批量删除 / 拷贝 / 评星 / 复制或移动到文件夹、右键菜单、⌘C 拷贝文件、编辑里的拉直、简洁模式（一个开关，只留看图和基本文件操作）、系统暂时解不了的 RAW 改为显示相机预览图。RAW 只看不改：要编辑先「导出为 JPEG」（⇧⌘E），再编辑导出的那一张
- v0.6 新增：右键「设为桌面壁纸」（换当前这一个桌面空间）；访达标签（缩略图和信息行显示色点，右键色点一排、⌃1 到 ⌃7 打标签，按标签筛选，和访达互通）；保护标记（文件「已锁定」时显示小锁，可以只看受保护的，受保护的照片一览不会删除、移动或改动）；右键「共享…」和「打开方式」；显示相机预览图的 RAW 缩略图上标黄色「预览」，点黄色标注可以看说明并导出为 JPEG；右键菜单重新分组
- 界面语言：简体中文、English

## 系统要求

- macOS 15（Sequoia）或更高版本；在 macOS 26（Tahoe）上使用液态玻璃外观
- Apple 芯片和 Intel 芯片的 Mac（发布包是通用二进制）

## 下载安装

1. 到 [GitHub Releases](https://github.com/paddychenc75/yilan/releases) 下载最新的 `Yilan-<版本>.zip`，解压后把 `Yilan.app` 拖进「应用程序」文件夹。
2. 这个 App 只做了 ad-hoc 签名，没有 Apple 开发者账号签名，也没有公证，所以第一次打开时 macOS 会提示「无法验证开发者」。有两种解决办法，任选一种：
   - **图形界面：** 先双击打开一次（会被拦下），然后到「系统设置 › 隐私与安全性」，往下找到关于 Yilan 的提示，点「仍要打开」。
   - **命令行：** 在终端执行
     ```sh
     xattr -dr com.apple.quarantine /Applications/Yilan.app
     ```
3. 之后就可以正常打开了。

可以用 `shasum -a 256 Yilan-<版本>.zip` 对照 Release 页面上的校验和。

## 从源码构建

需要 Xcode（支持 macOS 26 SDK）和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```sh
cd app
xcodegen generate
xcodebuild -project Yilan.xcodeproj -scheme Yilan -configuration Release \
  -derivedDataPath build/release build
```

运行测试：

```sh
xcodebuild -project Yilan.xcodeproj -scheme Yilan -destination 'platform=macOS' test
```

打发布包（Release 构建、ad-hoc 签名、打成 zip、输出 SHA-256，结果在 `dist/`）：

```sh
scripts/release.sh
```

## 测试素材和图片来源

- `app/Fixtures/` 里的测试样例全部是 CC0 或公共领域的素材，来源见 [app/Fixtures/CREDITS.md](app/Fixtures/CREDITS.md)。其中的相机 RAW 样张太大，没有放进仓库，下载地址也在这份清单里。

## 许可证

[MIT](LICENSE)，Copyright (c) 2026 PaddyChen。素材各自的许可见上面的来源说明。
