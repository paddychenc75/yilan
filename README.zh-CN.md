# 一览 Yilan

**简体中文** | [English](README.md)

<p align="center"><img src="docs/yilan-icon.png" width="128" alt="一览 Yilan 图标"></p>

**一览（Yilan）** 是一款 macOS 上看图和看视频的小工具：打开一个文件，就能用方向键或底部的缩略图栏翻看整个文件夹。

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

### 看图和看视频

- 打开一张图片或一个视频，一览列出同一个文件夹里所有支持的文件，按文件名排，数字按大小排（img2 在 img10 前面）。
- 用方向键、滚轮、画面两边的箭头或缩略图栏切换上一张、下一张（按 T 显示或隐藏缩略图栏），前后几张提前读好。
- 支持的格式：JPEG、PNG、HEIF/HEIC、WebP、GIF（动图）、SVG、TIFF、BMP，以及各品牌相机的 RAW；视频支持 MP4、M4V、MOV，包括 iPhone 的 HEVC 视频。
- RAW 先显示文件里内嵌的预览，再换成完整解码。macOS 暂时解不了的相机 RAW，改为显示相机存在文件里的 JPEG 预览图，缩略图上标黄色“预览”；要编辑，先“导出为 JPEG”（⇧⌘E）。
- 视频的控制条浮在画面上：可以改播放速度、逐帧后退和前进（, 和 .）、快退快进 5 秒（J 和 L）、在控制条上滚滚轮调进度，还能把当前画面存为 JPEG，放在视频旁边。
- “铺满窗口”（⇧F）让图片或视频铺满整个窗口；按 F 全屏。
- 幻灯片（⇧⌘F），可以选间隔、随机顺序和循环播放。
- 画廊视图和图标视图（按 G 切换）。图标视图里缩略图铺满窗口，和访达的图标视图类似。
- 信息面板（按 I）显示文件信息和 EXIF 拍摄信息。可以缩放、拖动、旋转显示，双击在适应窗口和实际大小之间切换。在设置里打开“切换图片时保持放大”，放大着切到下一张时沿用同样的比例和位置，方便比较连拍的几张。
- 每个文件夹记住自己的排序方式和上次看到哪一张。
- 文件夹里新加的文件会自动出现。
- 按 ? 查看全部快捷键。

### 挑片和整理

- 按 1–5 给照片和视频评星（按 0 清除）。默认记在原图旁边同名的 `.xmp` 小文件里，原图不动；JPEG、HEIF、TIFF、PNG 也可以在设置里选择写进文件。
- 按 ⌘F 筛选：星级、格式、访达标签、保护、相机、镜头、焦距、拍摄日期、方向。在信息面板里点相机、镜头、焦距、拍摄日期旁边的小漏斗，可以只看和这一张相同的。
- 按名称、拍摄时间或修改时间排序。
- 同名的 RAW 和 JPEG（或 HEIF）、实况照片的照片和视频，显示成一项，删除、移动时两个文件一起走；点实况照片角上的“实况”标记播放那一小段，RAW + JPEG 的一项可以“临时查看 RAW”；“只删除 RAW”只删掉其中的 RAW，也可以多选后一次做。不想合成的话，在“设置 › 浏览”里关掉。大疆、GoPro 放在视频旁边的同名小文件（.LRF、.LRV、.THM）在删除、移动视频时一起带上。
- 图标视图里选中多项后，可以一起评星、移到废纸篓（⌘Z 撤销）、按 ⌘C 拷贝，或者复制、移动到文件夹。
- 在设置里设好最多 3 个常用文件夹后，按 ⌥1–⌥3 把当前这一张或选中的移过去，也可以从“文件”菜单复制过去。

### 编辑

- 裁切、拉直、旋转、调整尺寸（按 E），默认另存为副本。
- 保存旋转。
- RAW 只看不改：先“导出为 JPEG”，再编辑导出的那一张。

### 和 macOS 一起用

- 访达标签：缩略图和信息行上显示色点，按 ⌃1–⌃7 打标签、⌃0 清除，可以按标签筛选，和访达里看到的是同一套。
- 在访达里“已锁定”的文件显示小锁，一览不会删除、移动或改动它们。
- 右键菜单里有“设为桌面壁纸”“共享…”“打开方式”。
- 在“设置 › 文件格式”里按格式选择哪些文件双击后用一览打开。
- 在 macOS 26 上使用液态玻璃外观。

### 界面语言

- 简体中文、English。

## 版本历史

每个版本改了什么，见 [GitHub Releases](https://github.com/paddychenc75/yilan/releases) 和 [`docs/release-notes/`](docs/release-notes/)。

## 系统要求

- macOS 15（Sequoia）或更高版本；在 macOS 26（Tahoe）上使用液态玻璃外观
- Apple 芯片和 Intel 芯片的 Mac（发布包是通用二进制）

## 下载安装

1. 到 [GitHub Releases](https://github.com/paddychenc75/yilan/releases) 下载最新的 `Yilan-<版本>.zip`，解压后把 `Yilan.app` 拖进“应用程序”文件夹。
2. 这个 App 只做了 ad-hoc 签名，没有 Apple 开发者账号签名，也没有公证，所以第一次打开时 macOS 会提示“无法验证开发者”。有两种解决办法，任选一种：
   - **图形界面：** 先双击打开一次（会被拦下），然后到“系统设置 › 隐私与安全性”，往下找到关于 Yilan 的提示，点“仍要打开”。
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
