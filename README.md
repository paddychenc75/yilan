# Yilan 一览

[简体中文](README.zh-CN.md) | **English**

<p align="center"><img src="docs/yilan-icon.png" width="128" alt="Yilan app icon"></p>

**Yilan (一览)** is an open-source photo and video viewer for macOS. Open one file to browse the whole folder. Switch shoots in the sidebar and use your own shortcuts to copy your picks into a separate folder for each shoot.

[Download Yilan](https://github.com/paddychenc75/yilan/releases) · [Installation](#download-and-install) · [What's new in v0.9.0](docs/release-notes/0.9.0.md#english) · macOS 15 or later

<p align="center"><img src="docs/screenshots/en-browse.jpg" width="820" alt="Coast selected in the folder sidebar with a thumbnail strip below the photo"></p>

## Pick photos with three keys

With custom shortcuts, you can browse with `A` and `D` and press `S` to keep a photo. **Quick Folders move files by default.** Choose **Copy** first to keep your originals in place.

1. The folder sidebar is open by default; press `⌃⌘S` to hide or show it. Drag folders from Finder into Favorites to switch between shoots with a click.
2. In **Settings › General › Quick Folders**, set the first destination to **Inside the Current Folder**, enter `Selects` and choose **Copy**.
3. In **Settings › Keyboard Shortcuts**, click the key beside each action and press its replacement. Assign `A` to **Previous**, `S` to **Send to Quick Folder 1** and `D` to **Next**.

Press `S` in Coast to copy a photo to `Coast/Selects`. Switch to Night and the same key copies your next pick to `Night/Selects`. Yilan creates each folder on the first copy and keeps the current photo on screen. Press `D` when you're ready to move on.

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/en-settings.jpg" alt="Quick Folder set to copy to Selects with S"></td>
    <td width="50%"><img src="docs/screenshots/en-keys.jpg" alt="Previous and Next reassigned to A and D"></td>
  </tr>
</table>

## Features

The shortcuts below are the defaults. Press `?` or click the keyboard button at the right of the title bar to see your current assignments.

### Browsing folders

- Click the folder name in the title bar to jump to a parent folder. Use `⌥⌘↑` or `⌥⌘↓` to visit the previous or next folder at the same level, skipping folders without photos.
- Open folders level by level in the sidebar, or search for one, without going in and out.
- In Icon View, double-click a folder to open it and press `⌘↑` to go back up. Press `⇧⌘N` to create a folder, or select photos and press `⌃⌘N` to move them into a new folder.
- Drag photos onto a folder in the sidebar or Icon View. By default, Yilan moves files on the same drive and copies them across drives. Hold `⌥` to copy or `⌘` to move.
- Open memory cards, external drives and network shares from Locations in the sidebar. Eject cards and external drives there too.

<p align="center"><img src="docs/screenshots/en-grid.jpg" width="820" alt="Icon View with subfolders first and three photos selected"></p>

### Viewing

- Open one image or video and Yilan lists every supported file in that folder, sorted by name with numbers in order (img2 comes before img10).
- Go to the previous or next item with the arrow keys, the scroll wheel, the on-screen arrows or the thumbnail strip (T shows or hides the strip). Neighboring files are loaded ahead of time.
- Formats: JPEG, PNG, HEIF/HEIC, WebP, GIF (animated), SVG, TIFF, BMP and camera RAW from many brands; MP4, M4V and MOV video, including iPhone HEVC video.
- RAW files show the embedded preview first, then the full decode. If your version of macOS can’t decode a camera’s RAW files yet, Yilan shows the JPEG preview stored in the file and marks it with a yellow Preview badge. You can export a RAW as JPEG (⇧⌘E).
- Click a video to play or pause. Change the playback speed, step one frame back or forward (, and .), skip 5 seconds (J and L), scrub with the scroll wheel over the control bar, and save the current frame as an image (`⇧⌘S`) or copy it (`⇧⌘C`).
- Fill Window (⇧F) shows the image or video edge to edge in the window; full screen with F.
- Gallery View and Icon View (G). Icon View fills the window with thumbnails, like Finder.
- Press I for file details and EXIF. Zoom and pan, or press R to rotate the view without changing the file. Double-click to switch between Zoom to Fit and Actual Size. When you’re zoomed in, the next image keeps the same zoom level and position so you can compare shots; you can turn this off in Settings.
- Each folder remembers the last item you viewed. All folders share one sort and group setting.
- New files in the folder appear as they arrive.
- In Settings › Keyboard Shortcuts, reassign keys, resolve conflicts or restore the default for an individual action.

<table>
  <tr>
    <td><img src="docs/screenshots/en-info.jpg" alt="Info panel with EXIF"></td>
    <td><img src="docs/screenshots/en-video.jpg" alt="Video playback with the control bar"></td>
  </tr>
</table>

### Slideshows and movies

- Press `⇧⌘F` to play your photos, with a choice of interval, shuffle and loop. Pick Panorama, Suspended, Camera or Projector, or no effect. You can also use the effects when viewing a single photo.
- Each effect has its own original track, and the music follows the effect by default. Use an audio file on your Mac instead, or mute it. When a video plays, the music stops and you hear the video’s own sound.
- Turn on Show date in Playback Options to show the month or full date each photo was taken. Photos with no date taken show nothing. Off by default.
- Export a set of photos as an MP4 movie with effects and music, up to 4K. Each movie uses one effect, and videos are skipped.

### Frames and signatures

- Frame your photos in 15 styles across five groups: gallery, instant, film, colors from the photo, and shooting details. Frame many photos at once, or pick a frame from a video. Yilan saves a new file and leaves the original alone.
- Sign with your name in one of six styles, including pen, ink and seal, or use an image of your own signature.

<table>
  <tr>
    <td><img src="docs/screenshots/en-slideshow.jpg" alt="Slideshow with the Panorama effect and playback bar"></td>
    <td><img src="docs/screenshots/en-frame.jpg" alt="Adding a frame to a photo, with styles below"></td>
  </tr>
</table>

### Picking and organizing

- Rate photos and videos with 1–5 (0 clears the rating) or the right-click menu. Hold `⇧` while rating to advance to the next photo. If automatic advance is on, holding `⇧` keeps you on the current photo.
- By default, Yilan saves ratings in a small `.xmp` file beside the original. For JPEG, HEIF, TIFF and PNG you can choose to write the rating into the file.
- Filter with ⌘F or the Filter button at the top right: photos or videos, rating, format, Finder tag, protection, camera, lens, focal length, date taken and orientation. In the Info Panel, click the small funnel next to the camera, lens, focal length or date to show only matching items.
- Sort by name or by date taken, modified, added or created. Icon View can group items by recency, day, month or year.
- A RAW and a JPEG (or HEIF) with the same name, and the photo and video of a Live Photo, show as one item. Deleting or moving the item takes both files. Click the LIVE badge to play a Live Photo, and use View RAW to look at the RAW of a RAW + JPEG item. Delete RAW Only removes just the RAW, also for many items at once. You can turn combining off in Settings › Browsing. Sidecar files that DJI and GoPro cameras save next to a video (.LRF, .LRV, .THM) are deleted and moved with it.
- In Icon View, select several items to rate them, move them to the Trash (⌘Z undoes it), copy them with ⌘C, or copy or move them to a folder.
- Set up to three Quick Folders (default keys `⌥1`–`⌥3`). Choose Move or Copy for each one. A destination can be a fixed folder, a subfolder of the current folder or a folder alongside it.
- Filter for photos without a color tag. Select multiple items and choose File › Copy File Names to get one name per line without extensions.

### Works with macOS

- Finder tags: color dots on thumbnails and in the info row, ⌃1–⌃7 to add a tag, ⌃0 to clear them, and a tag filter. Tags are the same ones Finder shows.
- Files locked in Finder show a lock. Yilan doesn’t delete, move or change them.
- Set as Desktop Wallpaper, Share… and Open With from the right-click menu. Yilan doesn’t edit photos; use Open With to change one in Preview or a photo editor.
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

1. Download the latest `Yilan-<version>.dmg` from [GitHub Releases](https://github.com/paddychenc75/yilan/releases), open it and drag Yilan into your Applications folder. You can also download `Yilan-<version>.zip`, unzip it and drag `Yilan.app` there.
2. The app is only ad-hoc signed. It is not signed with an Apple Developer ID and not notarized, so the first time you open it macOS will say it cannot verify the developer. There are two ways around that; use either one:
   - **GUI:** double-click the app once (it will be blocked), then open System Settings › Privacy & Security, scroll down to the message about Yilan and click “Open Anyway”.
   - **Command line:** run
     ```sh
     xattr -dr com.apple.quarantine /Applications/Yilan.app
     ```
3. After that it opens normally.

You can compare `shasum -a 256 <downloaded file>` with the checksum on the Release page.

## Build from source

You need Xcode with the macOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd app
xcodegen generate
xcodebuild -project Yilan.xcodeproj -scheme Yilan -configuration Release \
  -derivedDataPath build/release build
cd ..
```

Run tests from the repository root. The script queues concurrent runs and copies fixtures to a temporary directory.

```sh
scripts/run-tests.sh
```

Build the release package (Release build, ad-hoc signing, zip and dmg, SHA-256; output goes to `dist/`):

```sh
scripts/release.sh
```

## Test media and image credits

- The test samples in `app/Fixtures/` are all CC0 or public domain; sources are listed in [app/Fixtures/CREDITS.md](app/Fixtures/CREDITS.md). The camera RAW samples are too large for the repo; their download links are in the same file.

## License

[MIT](LICENSE), Copyright (c) 2026 PaddyChen. Media files keep the licenses listed in the credits above.
