# Yilan 一览

[简体中文](README.zh-CN.md) | **English**

<p align="center"><img src="docs/yilan-icon.png" width="128" alt="Yilan app icon"></p>

**Yilan (一览)** is a small image and video viewer for macOS. Open one file, then use the arrow keys or the thumbnail strip at the bottom to go through the whole folder.

## Preview

<p align="center"><img src="docs/screenshots/en-browse.jpg" width="820" alt="Browsing a folder with the thumbnail strip"></p>

<p align="center"><img src="docs/screenshots/en-grid.jpg" width="820" alt="Icon View with several photos selected"></p>

<table>
  <tr>
    <td><img src="docs/screenshots/en-info.jpg" alt="Info panel with EXIF"></td>
    <td><img src="docs/screenshots/en-video.jpg" alt="Video playback with the control bar"></td>
  </tr>
</table>

## Features

### Viewing

- Open one image or video and Yilan lists every supported file in that folder, sorted by name with numbers in order (img2 comes before img10).
- Go to the previous or next item with the arrow keys, the scroll wheel, the on-screen arrows or the thumbnail strip (T shows or hides the strip). Neighboring files are loaded ahead of time.
- Formats: JPEG, PNG, HEIF/HEIC, WebP, GIF (animated), SVG, TIFF, BMP and camera RAW from many brands; MP4, M4V and MOV video, including iPhone HEVC video.
- RAW files show the embedded preview first, then the full decode. If your version of macOS can’t decode a camera’s RAW files yet, Yilan shows the JPEG preview stored in the file and marks it with a yellow Preview badge; use Export as JPEG (⇧⌘E) to get a JPEG you can edit.
- Videos play with a control bar that floats over the picture. Change the playback speed, step one frame back or forward (, and .), skip 5 seconds (J and L), scrub with the scroll wheel over the control bar, and save the current frame as a JPEG next to the video.
- Fill Window (⇧F) shows the image or video edge to edge in the window; full screen with F.
- Slideshow (⇧⌘F) with a choice of interval, shuffle and loop.
- Gallery View and Icon View (G). Icon View fills the window with thumbnails, like Finder.
- Info Panel (I) with file details and EXIF. Zoom, pan and rotate the display; double-click switches between fit to window and actual size. Turn on Keep Zoom When Switching Images in Settings to compare shots in a burst at the same zoom level and position.
- Each folder remembers its own sort order and the last item you viewed.
- New files in the folder appear as they arrive.
- Press ? to see all keyboard shortcuts.

### Picking and organizing

- Rate photos and videos with 1–5 (0 clears the rating). By default the rating goes into a small `.xmp` file next to the original, so the original is never changed; for JPEG, HEIF, TIFF and PNG you can choose to write it into the file instead.
- Filter with ⌘F: rating, format, Finder tag, protection, camera, lens, focal length, date taken and orientation. In the Info Panel, click the small funnel next to the camera, lens, focal length or date to show only matching items.
- Sort by name, date taken or date modified.
- A RAW and a JPEG (or HEIF) with the same name, and the photo and video of a Live Photo, show as one item. Deleting or moving the item takes both files. Click the LIVE badge to play a Live Photo, and use View RAW to look at the RAW of a RAW + JPEG item. Delete RAW Only removes just the RAW, also for many items at once. You can turn combining off in Settings › Browsing. Sidecar files that DJI and GoPro cameras save next to a video (.LRF, .LRV, .THM) are deleted and moved with it.
- In Icon View, select several items to rate them, move them to the Trash (⌘Z undoes it), copy them with ⌘C, or copy or move them to a folder.
- Set up to three favorite folders in Settings, then move the current item or the selection there with ⌥1–⌥3, or copy it from the File menu.

### Editing

- Crop, straighten, rotate and resize (E). The result is saved as a copy by default.
- Save a rotation to the file.
- RAW files are view-only. Export as JPEG first, then edit the copy.

### Works with macOS

- Finder tags: color dots on thumbnails and in the info row, ⌃1–⌃7 to add a tag, ⌃0 to clear them, and a tag filter. Tags are the same ones Finder shows.
- Files locked in Finder show a lock. Yilan doesn’t delete, move or change them.
- Set as Desktop Wallpaper, Share… and Open With from the right-click menu.
- Choose in Settings › File Formats which formats open in Yilan when you double-click them.
- On macOS 26 the app uses the Liquid Glass look.

### Languages

- Simplified Chinese and English.

## Release history

See [GitHub Releases](https://github.com/paddychenc75/yilan/releases) and [`docs/release-notes/`](docs/release-notes/) for what changed in each version.

## Requirements

- macOS 15 (Sequoia) or later; on macOS 26 (Tahoe) the app uses the Liquid Glass look
- Apple silicon and Intel Macs (the release build is a universal binary)

## Download and install

1. Download the latest `Yilan-<version>.zip` from [GitHub Releases](https://github.com/paddychenc75/yilan/releases), unzip it and drag `Yilan.app` into your Applications folder.
2. The app is only ad-hoc signed. It is not signed with an Apple Developer ID and not notarized, so the first time you open it macOS will say it cannot verify the developer. There are two ways around that; use either one:
   - **GUI:** double-click the app once (it will be blocked), then open System Settings › Privacy & Security, scroll down to the message about Yilan and click “Open Anyway”.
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
