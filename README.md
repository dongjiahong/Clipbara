<p align="center">
  <img src="Clipbara/Resources/Assets.xcassets/AppIcon.appiconset/256.png" width="128" height="128" alt="Clipbara icon">
</p>

<h1 align="center">Clipbara</h1>

<p align="center">
  A fast, lightweight, native macOS clipboard manager — focused on clean copy-paste workflows with low power usage, disk-backed blob offloading, OOM protection, and self-healing global hotkeys.
</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a>
</p>

## Highlights

- **Pure & Lightweight**: Strictly focused on clipboard history, pinboards, quick look, and sequential paste queue — zero AI, OCR, or background bloat.
- **Event-Driven & Power-Saving Monitor**:
  - Combines app-activation & panel-open instant checks with a coalesced `DispatchSourceTimer`.
  - Completely pauses polling during display sleep, system sleep, or screen lock (`0` wakeups).
  - Automatically backs off from `0.5s` (active) → `1s` → `3s` → `8s` (deep idle), and doubles intervals under Low Power Mode or thermal throttling.
- **Disk-Backed Blob Offloading (`BlobStore`)**:
  - Payloads `>= 64 KB` are offloaded atomically to disk so SwiftData stays lean.
  - Card lists read cached byte counts (`displayByteCount`) without faulting large images into RAM.
  - Automatic orphan blob cleanup on startup and undo-safe deletion lifecycle.
- **OOM Protection & Low-RAM Image Pipeline**:
  - Prefers compressed `.png` / `.jpeg` over uncompressed `.tiff` (with `ImageIO` TIFF→PNG transcoding for large TIFFs).
  - Enforces hard capture ceilings (`32 MB` images, `5 MB` text/HTML/RTF).
  - Uses `CGImageSourceCreateThumbnailAtIndex` downsampling and responds to macOS memory pressure events plus 60s idle thumbnail cache eviction.
- **Self-Healing Global Hotkeys (`HotkeyHealthMonitor`)**:
  - Automatically rebinds Carbon global shortcuts (`Cmd+Shift+V`, etc.) after Chinese/English IME switches (`kTISNotifySelectedKeyboardInputSourceChanged`), sleep/wake, screen unlock, and display changes.
  - Guards `PanelController` against stuck hide animations and window/visibility state desyncs.

## Default Shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd + Shift + V` | Toggle history panel |
| `Enter` | Paste selected clip |
| `Shift + Enter` | Paste as plain text (or toggle formatting) |
| `Space` | Quick Look preview |
| `Left / Right` | Navigate clips |
| `Cmd + 1–9` | Switch between History and Pinboards |
| `Cmd + E` | Edit plain-text clip |
| `Cmd + Z` | Undo deletion / edit |
| `Esc` | Close preview / search / panel |

## Requirements

- macOS 14.0+
- Xcode 16+ (Swift 6)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build & Run

```bash
# 1. Generate Xcode project
xcodegen generate

# 2. Build Debug app
xcodebuild -project Clipbara.xcodeproj -scheme Clipbara -configuration Debug build

# 3. Run unit tests
xcodebuild -project Clipbara.xcodeproj -scheme ClipbaraTests -configuration Debug test
```

## License

GNU General Public License v3.0. See [LICENSE](LICENSE).
