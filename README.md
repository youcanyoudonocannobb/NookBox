<div align="center">
  <img src="docs/brand/nookbox.png" alt="NookBox logo" width="104">
  <h1>NookBox</h1>
  <p><strong>One native macOS menu bar toolkit for screenshots, recording, OCR, translation, clipboard history, smart launching, developer conversions, and Finder super context menus.</strong></p>
  <p>
    <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest"><img src="https://img.shields.io/github/v/release/youcanyoudonocannobb/shiguang-screenshot?style=flat-square&color=0C6EF3" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple" alt="macOS 15+ Apple Silicon">
    <img src="https://img.shields.io/badge/Swift%206-AppKit%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6 AppKit and SwiftUI">
    <img src="https://img.shields.io/badge/Dependencies-Zero%203rd%20Party-10B981?style=flat-square" alt="Zero third-party dependencies">
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest"><strong>Download Latest DMG</strong></a> ·
    <a href="#visual-tour">Visual Tour</a> ·
    <a href="#default-global-shortcuts">Shortcuts</a> ·
    <a href="docs/BUILDING.md">Build from Source</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/demo-annotate.gif" alt="NookBox annotation demo: adding a rectangle, arrow, numbered callouts, and pixel mosaic mask on a capture" width="920">
</p>

> Earlier releases were named **PawShot**. NookBox reuses the same bundle ID and settings directory so upgrading keeps your configuration intact.

## Why NookBox

Built purely with **SwiftUI and AppKit** (zero third-party Swift dependencies), NookBox stays lightweight in your menu bar and replaces half a dozen single-purpose utilities:

| Module | What it does |
| --- | --- |
| **Capture & Annotate** | Region drag or single-click window capture (Stage Manager friendly, can capture NookBox Settings too). Rectangle, Ellipse, Line, Single/Double Arrow, Pen, Highlighter, Numbered Callouts, Text (Plain / Outlined / Highlighted), Blur & Pixel Mosaic, Eyedropper. Click any mark to move, resize, or adjust exact `pt` size. Pin captures to desktop with scroll-to-zoom, hover opacity, and double-click/`Esc` dismiss. |
| **Record & Long Screenshot** | Record any region as silent **MP4** or **GIF** with a draggable floating bar, pause/resume, and instant clipboard copy. Take **scrolling long screenshots** automatically, manually, or by **holding `S` to scroll**, with a live stitched preview. |
| **On-Device OCR & QR** | Local Vision-powered **Text OCR**, **Table OCR** (Markdown copy + CSV export), **Formula OCR** (LaTeX), and **QR Code** detection with one-click browser open. |
| **Multi-Engine Translation** | Default **Google Translate**, on-device **Apple Translation**, or **AI Translation** (`OpenAI Chat`, `OpenAI Responses`, `Claude Messages`, `Claude Messages Bearer`, `Gemini`) with one-click config import from **Magpie** / **Claude Code (CC Switch)** and automatic model fetching. Supports **in-place image translation**, screenshot/clipboard/text translation, and a **selection translation popup** (works across native and Electron apps). |
| **Smart Launcher (`⌥⇧X`)** | Draggable, pinnable Spotlight-style launcher with **Space-triggered Mode Tags**: search apps (English / Chinese / Pinyin / initials like `wx` → WeChat), search local files with `/`, generate 5 variable-naming styles (`xt`/`dt`/`snake`/`kebab`/`const`, Chinese → English), convert colors (`#HEX`/`rgb`/`hsl`), convert Unix timestamps (`ts`), encode/decode (`b64`/`url`/`uni`/`hex`), generate random test data (`random`), check local `ip`, and auto-paste straight into your active cursor. |
| **Toolbox, Quick Actions & Clipboard** | **Developer Toolbox** with syntax-highlighted JSON formatting/minifying/sorting/comment-stripping/escaping + `⌘F`/`⌘G` search, plus Base64 (URL-safe & JWT), URL, Unicode, and Hex encode/decode. **Quick Actions** with 12 built-in random generators and custom `${var}` templates. **Clipboard History (`⌥⇧V`)** with text/type filters, cursor auto-paste, and 30-day auto-cleanup. |
| **Finder Super Context Menu** | Native Finder extension (`PawShotFinder`) with colorful tile icons, 1- or 2-level menu depth, **17 new-file templates** (`.txt`, `.md`, `.rtf`, valid `.docx`/`.xlsx`/`.pptx`, `.json`, `.yaml`, `.xml`, `.csv`, `.sql`, `.html`, `.css`, `.js`, `.ts`, `.py`, `.sh`), **6 archive formats** (`ZIP`, `TAR.GZ`, `7Z`, `TAR.XZ`, `TAR.BZ2`, `TAR`) + safe extract, Copy To / Move To favorite folders, Permanent Delete (with protected-path guard), Open With custom apps, Copy Path/Name, and Open in Terminal. |

## Visual tour

### Smart Launcher & Space-Triggered Mode Tags

Press `⌥⇧X`, type a trigger followed by `Space` to lock a Mode Tag, and press `Return` (or `⌘1`–`⌘5`) to copy and auto-paste at your cursor.

<p align="center">
  <img src="docs/screenshots/demo-launcher.gif" alt="NookBox Smart Launcher animated demo cycling through variable naming, color conversion, Base64 encode/decode, and timestamp conversion" width="880">
</p>

| Input | What happens |
| --- | --- |
| `xt ` + `coastal trail` | Generates `coastalTrail`, `CoastalTrail`, `coastal_trail`, `coastal-trail`, `COASTAL_TRAIL` (translates Chinese to English automatically) |
| `#0C6EF3` or `color ` | Live color swatch + instant `HEX` / `RGB` / `HSL` conversion |
| `b64 ` / `url ` / `uni ` / `hex ` | Live encode & decode in place |
| `ts ` + timestamp or date | Converts 10/13-digit Unix timestamps, ISO 8601 (UTC), and local time |
| `random ` / `ip` | Generates names, emails, phones, addresses, IDs, UUIDs, passwords, or reads local IPv4/IPv6 |
| `/ ` + keyword or path | Searches local files via Spotlight or jumps directly to a path in Finder |
| App name / Pinyin / initials | Launches apps directly (e.g., `wx` → WeChat) |

### On-Device Table, Formula & Text OCR

Keep the source capture on the left while NookBox reconstructs structured tables on the right. Switch between **Text**, **Table**, and **Formula** modes, copy Markdown, or export CSV.

<p align="center">
  <img src="docs/screenshots/table-ocr.jpg" alt="NookBox Table OCR with the source capture on the left and reconstructed 3-column table on the right" width="900">
</p>

### Multi-Engine & In-Place Translation

Switch between **Google Translate**, **Apple Translation**, and custom **AI providers** on the fly. Supports auto language detection, 8 target languages, line-break merging, in-place image translation, and a floating selection-translation popup.

<p align="center">
  <img src="docs/screenshots/translate.jpg" alt="NookBox Translation workspace showing Google, Apple, and AI engines side by side" width="900">
</p>

### Developer Toolbox (JSON & Encoding)

Format, minify, sort keys, strip comments, escape/unescape JSON with syntax highlighting and `⌘F` / `⌘G` incremental search, or switch to the Encoding tab for Base64 (incl. URL-safe & JWT), URL, Unicode, and Hex conversions.

<p align="center">
  <img src="docs/screenshots/toolbox.jpg" alt="NookBox Developer Toolbox showing syntax-highlighted JSON with Cmd+F search" width="900">
</p>

### Preferences, Themes, Languages & In-App Self-Updater

Pin any panel on top, switch between Light / Dark / System themes, choose from **4 interface languages** (English, 简体中文, 日本語, 한국어), pick a custom menu bar icon, back up settings as JSON, and check for signed GitHub Releases updates right inside Settings (SHA-256 verified, preserving all preferences).

<p align="center">
  <img src="docs/screenshots/settings.jpg" alt="NookBox General preferences showing permissions, appearance, 4 languages, menu bar icon, and v0.1.2 self-updater" width="900">
</p>

## Install & get started

1. Download the DMG from the [latest release](https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest) and drag **NookBox.app** into `/Applications`.
2. Launch NookBox and click its menu bar icon (or press `⌥⇧S`) to capture. Grant **Screen Recording** permission when macOS prompts you.
3. Grant **Accessibility** permission if you use selection translation, automatic scrolling screenshots, or auto-paste at cursor.
4. For Finder context menu actions, open **Settings → Tools → Finder Actions**, click **System Settings**, and enable NookBox's Finder Sync extension. Grant **Full Disk Access** only if you want actions inside protected folders across your disk.

## Default global shortcuts

| Action | Default Shortcut |
| --- | --- |
| Capture region / window | `⌥⇧S` |
| Capture & OCR | `⌥⇧O` |
| Capture & translate | `⌥⇧T` |
| Clipboard history | `⌥⇧V` |
| Translate clipboard | `⌥⇧C` |
| Translate selected text | `⌥⇧D` |
| Smart Launcher | `⌥⇧X` |

Every shortcut can be recorded or typed manually (including `Shift+Space`), and **11 additional actions** (pin, scroll capture, video/GIF record, toolbox, quick actions, etc.) can be assigned in **Settings → Shortcuts**. Press `Esc` to cancel a capture or dismiss pinned images and floating panels.

## Privacy, storage & backups

- **Local by default**: OCR, QR scanning, clipboard history, and screenshot history run and stay on your Mac.
- **Automatic cleanup**: Screenshot and clipboard history automatically prune items older than **30 days** (configurable), and temporary cache files are pruned after **45 days**.
- **External translation**: Google Translate and optional AI Translation send only the text you explicitly translate to the selected endpoint. Apple Translation runs on device.
- **Safe backups**: Export or import JSON settings under **Settings → General → Configuration backup**. Backups intentionally exclude API keys, history, and macOS permissions.

## Development & feedback

Built with Swift 6, SwiftUI, and AppKit — zero third-party packages.
[Build, test & release guide](docs/BUILDING.md) · [Report an issue](https://github.com/youcanyoudonocannobb/shiguang-screenshot/issues)
