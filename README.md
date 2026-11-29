# Yilan 一览

[简体中文](README.zh-CN.md) | **English**

<p align="center"><img src="docs/yilan-icon.svg" width="128" alt="Yilan app icon"></p>

**Yilan (一览)** is a small image and video viewer for macOS. Open one file and browse the whole folder from a thumbnail strip at the bottom. Arrow keys switch instantly, and camera RAW files open fast.

## Preview

<p align="center"><img src="docs/screenshots/en-browse.jpg" width="820" alt="Browsing a folder with the thumbnail strip"></p>

<p align="center"><img src="docs/screenshots/en-grid.jpg" width="820" alt="Icon view with several photos selected"></p>

<table>
  <tr>
    <td><img src="docs/screenshots/en-info.jpg" alt="Info panel with EXIF"></td>
    <td><img src="docs/screenshots/en-video.jpg" alt="Video playback with the control bar"></td>
  </tr>
</table>

## Features

- Open one image or video and the app lists every supported file in that folder, in natural filename order
- Switch between All / Images only / Videos only, with counts
- Floating thumbnail strip that stays smooth with thousands of files; thumbnails are generated in the background and cached
- Neighbouring files are preloaded; switch with arrow keys, scroll wheel, on-screen arrows or by clicking a thumbnail
- JPEG, PNG, WebP, HEIC/HEIF, GIF (animated), SVG, TIFF, BMP and camera RAW from many brands (the embedded preview shows first, the full decode replaces it in the background)
- MP4, M4V and MOV playback (including iPhone HEVC video) with a floating control bar
- Zoom, pan, double-click to toggle fit-to-window and actual size, rotate
- New in v0.2: info panel (press I: file info and EXIF), move to Trash with ⌘Z undo, full screen (press F), live folder sync (new files are highlighted), and a keyboard shortcuts page in Settings
- New in v0.3: star ratings (press 1 to 5; stored in a small `.xmp` file next to the photo, the photo is never changed), filter by rating and format (⌘F), basic editing (press E: crop, rotate, resize; saved as a copy by default), save rotation, a zoom control in the top bar, update reminders, and setting Yilan as the default app from Settings
- New in v0.5: icon view (press G: thumbnails fill the window, like Finder), multiple selection with batch delete, copy, rating and copy / move to folder, right-click menus, copy files with ⌘C, straighten in the editor, Simple Mode (one switch that leaves only viewing and basic file actions), and a camera-preview fallback for RAW files your macOS cannot decode yet. RAW files are view-only: use Export as JPEG (⇧⌘E) to get an editable copy
- New in v0.6: Set as Desktop Wallpaper from the right-click menu (changes the current desktop Space); Finder tags (colour dots on thumbnails and in the info row, a row of colour dots in the right-click menu and ⌃1 to ⌃7 to tag, filter by tag, all shared with Finder); protection marks (a lock on files that are Locked, a filter to show only protected ones, and Yilan never deletes, moves or changes a protected photo); Share… and Open With in the right-click menu; RAW files shown from the camera preview get a yellow "Preview" badge, and clicking the yellow label explains it and offers Export as JPEG; regrouped right-click menus
- UI languages: Simplified Chinese and English

## Requirements

- macOS 15 (Sequoia) or later; on macOS 26 (Tahoe) the app uses the Liquid Glass look
- Apple silicon and Intel Macs (the release build is a universal binary)

## Download and install

1. Download the latest `Yilan-<version>.zip` from [GitHub Releases](https://github.com/paddychenc75/yilan/releases), unzip it and drag `Yilan.app` into your Applications folder.
2. The app is only ad-hoc signed. It is not signed with an Apple Developer ID and not notarized, so the first time you open it macOS will say it cannot verify the developer. There are two ways around that; use either one:
   - **GUI:** double-click the app once (it will be blocked), then open System Settings › Privacy & Security, scroll down to the message about Yilan and click "Open Anyway".
   - **Command line:** run
     ```sh
     xattr -dr com.apple.quarantine /Applications/Yilan.app
     ```
3. After that it opens normally.

You can compare `shasum -a 256 Yilan-<version>.zip` with the checksum on the Release page.

## Build from source

You need Xcode with the macOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd app
xcodegen generate
xcodebuild -project Yilan.xcodeproj -scheme Yilan -configuration Release \
  -derivedDataPath build/release build
```

Run the tests:

```sh
xcodebuild -project Yilan.xcodeproj -scheme Yilan -destination 'platform=macOS' test
```

Build the release package (Release build, ad-hoc signing, zip, SHA-256; output goes to `dist/`):

```sh
scripts/release.sh
```

## Test media and image credits

- The test samples in `app/Fixtures/` are all CC0 or public domain; sources are listed in [app/Fixtures/CREDITS.md](app/Fixtures/CREDITS.md). The camera RAW samples are too large for the repo; their download links are in the same file.

## License

[MIT](LICENSE), Copyright (c) 2026 PaddyChen. Media files keep the licenses listed in the credits above.
