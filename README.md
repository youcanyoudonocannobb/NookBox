<div align="center">
  <img src="docs/brand/nookbox.png" alt="NookBox logo" width="104">
  <h1>NookBox</h1>
  <p><strong>One native macOS menu bar toolkit for screenshots, screen recording with audio &amp; live drawing, PDF editing, OCR, translation, clipboard history, smart launching, developer conversions, watermark tools, and Finder super context menus.</strong></p>
  <p>
    <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/NookBox/releases/latest"><img src="https://img.shields.io/github/v/release/youcanyoudonocannobb/NookBox?style=flat-square&color=0C6EF3" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple" alt="macOS 15+ Apple Silicon">
    <img src="https://img.shields.io/badge/Swift%206-AppKit%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6 AppKit and SwiftUI">
    <img src="https://img.shields.io/badge/Dependencies-Zero%203rd%20Party-10B981?style=flat-square" alt="Zero third-party dependencies">
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/NookBox/releases/latest"><strong>Download Latest DMG</strong></a> ·
    <a href="#visual-tour">Visual Tour</a> ·
    <a href="#default-global-shortcuts">Shortcuts</a> ·
    <a href="docs/BUILDING.md">Build from Source</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="NookBox recording demo: live pen, arrow, rectangle, and ellipse annotations drawn over a screen recording while the floating control bar shows audio toggles and a ticking timer" width="860">
</p>

> Earlier releases were named **PawShot** and used a legacy internal identifier. NookBox migrates the existing settings directory and preferences automatically on first launch, so your configuration carries over. macOS may ask you to re-grant Screen Recording or Accessibility access after the identity change.

## Why NookBox

Built purely with **SwiftUI and AppKit** (zero third-party Swift dependencies), NookBox stays lightweight in your menu bar and replaces half a dozen single-purpose utilities:

| Module | What it does |
| --- | --- |
| **Capture & Annotate** | Region drag or single-click window capture (Stage Manager friendly, can capture NookBox Settings too). Whole-window snapping by default, `Tab` toggles sub-element snapping, and a frozen-screen mode keeps external right-click menus capturable. Rectangle, Ellipse, Line, Single/Double Arrow, Pen, Highlighter, Numbered Callouts, Text (Plain / Outlined / Highlighted), Blur & Pixel Mosaic, Eyedropper. Click any mark to move, resize, or adjust exact `pt` size. Selection superpowers: `Space` pans while dragging, `Shift` locks a 1:1 square, `Option` resizes from center, `D` recalls the last region, `⌘A`/`F` selects the full display, scroll-wheel cycles overlapping windows, arrow keys nudge (and `⌥+Arrows` fine-tunes after selection), double-click outside copies, right-click outside cancels, and GPU-layer handles keep resizing smooth. Pin captures to desktop with scroll-to-zoom, hover opacity, and double-click/`Esc` dismiss. |
| **Screen Recording & Live Drawing** | Record any region as **MP4 with audio** or **GIF**. For MP4, **system audio** is on by default (NookBox's own sounds are automatically excluded) and the floating bar offers independent **System Audio** and **Microphone** toggles — switch them before recording, while paused, or mid-recording with seamless audio/video concatenation and A/V sync. **Live drawing** lets you draw directly over the recording region while capturing: Pen, Arrow, Rectangle, Ellipse (`Shift` locks aspect ratio or 45° angles), 6 preset colors, 3 stroke widths, Undo/Redo, and Clear. Strokes are recorded straight into the MP4/GIF without stealing focus; click the active tool again or press `Esc` to return to click-through mode. Streamlined draggable control bar with pause/resume, cancel, and finish & copy. |
| **Scrolling Long Screenshots** | Capture long content automatically, manually, or by **holding `S` to scroll**, with a live stitched preview. |
| **On-Device OCR & QR** | Local Vision-powered **Text OCR**, **Table OCR** (Markdown copy + CSV export), **Formula OCR** (LaTeX), and **QR Code** detection with a draggable result popover and one-click browser open. |
| **Multi-Engine Translation** | Default **Google Translate**, on-device **Apple Translation**, or **AI Translation** (`OpenAI Chat`, `OpenAI Responses`, `Claude Messages`, `Claude Messages Bearer`, `Gemini`) with one-click config import from **Magpie** / **Claude Code (CC Switch)** and automatic model fetching. Auto language detection, 8 target languages, line-break merging, **in-place image translation** with progressive batch rendering, screenshot/clipboard/text translation, and a pinnable **selection translation popup** (works across native and Electron apps). |
| **Smart Launcher (`⇧Space`)** | Draggable, pinnable Spotlight-style launcher that follows the display under your pointer, with **Space-triggered Mode Tags**. Search apps (English / Chinese / Pinyin / initials like `wx` → WeChat) with live discovery of newly installed or downloaded `.app` bundles; search local files with `/` (Spotlight + directory scan) or jump to a path; generate 5 variable-naming styles (`xt`/`dt`/`snake`/`kebab`/`const`, Chinese → English automatic); convert colors (`#HEX`/`rgb`/`hsl`) or open the pixel-grid **screen color picker** (`color` / `取色` / `qs`); convert Unix timestamps (`ts`); encode/decode (`b64`/`url`/`uni`/`hex`); generate random test data (`random`, 12 generators); check local `ip`; **search macOS System Settings** (Wi-Fi, Bluetooth, Network, VPN, Battery, Displays, Appearance/Dark Mode, Keyboard, Trackpad, Sound, Accessibility, Login Items & Extensions, Time Machine…) plus Privacy & Security deep links (Screen Recording, Accessibility, Automation, Full Disk Access, Firewall…) and third-party `.prefPane` extensions using Chinese, English, Pinyin, initials, or synonyms (prefixes `系统设置 …` / `settings …`, `⌘1`–`⌘9` jumps straight there); run power/session actions (Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, Screen Saver, Empty Trash); and auto-paste results into the active cursor. |
| **Developer Toolbox: JSON, Diff, Encoding, QR & Code Convert** | **JSON Editor** with syntax highlighting, format, minify, sort keys (asc/desc), strip comments, escape/unescape, and `⌘F`/`⌘G` incremental search (full-width/half-width punctuation & case-insensitive). **Native folding** for `{…}` objects and `[…]` arrays via gutter chevrons, clickable `⋯ N items / N fields` pills, collapse/expand all, and auto-unfold on search hit or edit. **One-click desensitization** masks phone numbers, ID numbers, emails, bank cards, IPv4 addresses, tokens/secrets/passwords, names, and addresses, plus **AI JSON repair**. **Code / Text Diff** supports 2-way and 3-way full-width side-by-side views, character-level inline highlights, diff summaries, **Prev / Next** navigation, click-to-focus rows, a **Diffs Only** filter, and 3-way conflict detection. **Encoding** covers Base64 (incl. URL-safe & JWT), URL, Unicode, and Hex; **QR Code** generator with customizable styles; **Code Convert** handles JS ↔ TS, Java ↔ Go, Python, Swift, and JSON data models. |
| **PDF & Image Watermark Toolbox** | **PDF**: convert files and images to PDF; rotate, reorder, delete, merge, extract pages, add text annotations and watermarks, and edit metadata. **PDF content editing**: click any detected text line to edit content, size, color, bold, or italic; click any image to replace, drag to move, proportionally resize, switch aspect-fit / fill-crop, or delete; insert new text and images on any page with live canvas preview, right-hand inspector, synced thumbnails, and unified undo snapshots. **Image Watermark**: add custom text watermarks (tiled, centered, corners) or logo watermarks with font size, rotation, color, opacity, and tile spacing; remove watermarks with **Smart Lossless** or **Inpaint Patch** modes across the full image or a brushed region; paste images directly or pick from clipboard images. |
| **Quick Actions & Clipboard History** | **Quick Actions** with 12 built-in random data generators and custom `${var}` templates (including regex variables) that can auto-paste into the active app. **Clipboard History (`⌥V`)** with text/type filters, search, cursor auto-paste, and 30-day auto-cleanup. Hover a row to preview the full text or an image/video/GIF preview, and pin entries (`⌘P`) to keep them on top and protected from automatic cleanup. |
| **Finder Super Context Menu** | Native Finder extension (`PawShotFinder`) with colorful tile icons, 1- or 2-level menu depth, **17 new-file templates** (`.txt`, `.md`, `.rtf`, valid `.docx`/`.xlsx`/`.pptx`, `.json`, `.yaml`, `.xml`, `.csv`, `.sql`, `.html`, `.css`, `.js`, `.ts`, `.py`, `.sh`), **new file with a custom extension**, **6 archive formats** (`ZIP`, `TAR.GZ`, `7Z`, `TAR.XZ`, `TAR.BZ2`, `TAR`) + safe extract, Copy To / Move To favorite folders, Permanent Delete (with protected-path guard), Open With custom apps, Copy Path/Name, Open in Terminal, and Show/Hide Hidden Files. |
| **Preferences, Themes, Languages & Self-Updater** | Light / Dark / System appearance, **4 interface languages** (English, 简体中文, 日本語, 한국어), custom menu bar icon, Always-on-Top panels, JSON configuration backup import/export (excluding API keys, history, and macOS permissions), and an in-app self-updater with 4-way parallel HTTP Range downloads, mirror racing, GitHub API SHA-256 digest verification, 30-minute ETag background checks (plus startup retry, wake, and menu-open checks), and a menu bar red dot when an update is available. |

## Visual tour

### Live Recording with Audio & Live Drawing

Hit record on any region and annotate in real time while recording. The floating control bar shows the timer, System Audio and Microphone toggles, Pause/Resume, Cancel, and Finish & Copy; the drawing tray switches between Pen, Arrow, Rectangle, and Ellipse with 6 colors, 3 widths, Undo/Redo, and Clear. Hold `Shift` to lock square/ellipse proportions or 45° arrow angles, and press `Esc` (or click the active tool) to hand the mouse back to the app you are recording.

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="Animated demo of NookBox live drawing during recording: pen underline, ellipse, arrow, rectangle, ellipse, and check mark appear over a recorded page as the timer ticks" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/recording.jpg" alt="NookBox recording in progress: annotated article area with the floating control bar below showing MP4 timer, system audio, microphone, and live drawing tools" width="900">
</p>

### Capture & Annotate

From region selection to a finished, annotated screenshot: selection interactions stay out of your way, and any annotation can be re-selected, moved, resized, or fine-tuned in `pt`.

<p align="center">
  <img src="docs/screenshots/demo-annotate.gif" alt="NookBox annotation demo: adding a rectangle, arrow, numbered callouts, and pixel mosaic mask on a capture" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/annotation-editor.jpg" alt="NookBox annotation editor with numbered callouts, arrows, rectangle highlight, text labels, and toolbar" width="900">
</p>

### Smart Launcher: Mode Tags, Variable Naming, Color Picker & System Settings Search

Press `⇧Space`, type a trigger followed by `Space` to lock a Mode Tag, then press `Return` (or `⌘1`–`⌘9`) to copy and auto-paste at your cursor.

<p align="center">
  <img src="docs/screenshots/demo-launcher.gif" alt="NookBox Smart Launcher animated demo cycling through variable naming, color conversion, Base64 encode/decode, and timestamp conversion" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/launcher.jpg" alt="NookBox Smart Launcher generating five variable naming styles for coastal trail" width="900">
  <br>
  <img src="docs/screenshots/launcher-settings.jpg" alt="NookBox Smart Launcher searching macOS System Settings for privacy, listing Privacy & Security panes with ⌘1–⌘5 shortcuts" width="900">
</p>

| Input | What happens |
| --- | --- |
| `xt ` + `coastal trail` | Generates `coastalTrail`, `CoastalTrail`, `coastal_trail`, `coastal-trail`, `COASTAL_TRAIL` (translates Chinese to English automatically) |
| `#0C6EF3` or `color ` / `取色` / `qs` | Live color swatch + instant `HEX` / `RGB` / `HSL` conversion; the color commands open a pixel-grid screen picker that copies `#HEX` |
| `b64 ` / `url ` / `uni ` / `hex ` | Live encode & decode in place |
| `ts ` + timestamp or date | Converts 10/13-digit Unix timestamps, ISO 8601 (UTC), and local time |
| `random ` / `ip` | Generates names, emails, phones, addresses, IDs, UUIDs, passwords, or reads local IPv4/IPv6 |
| `/ ` + keyword or path | Searches local files via Spotlight + directory scan, or jumps directly to a path in Finder |
| App name / Pinyin / initials | Launches apps directly (e.g., `wx` → WeChat), including apps installed or downloaded while NookBox is running |
| `settings wifi` / `系统设置 键盘` / `隐私` | Searches macOS System Settings panes, Privacy & Security deep links, and third-party `.prefPane`s by Chinese, English, Pinyin, initials, or synonyms; `⌘1`–`⌘9` jumps straight there |
| Power & session actions | Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, Screen Saver, and Empty Trash |

### PDF Conversion & Content Editing

Convert files and images into PDF, rearrange pages, and edit content in place. Click text to change its wording, size, color, bold, or italic; click an image to replace, move, proportionally scale, switch fit/fill crop, or delete; and insert new text or images anywhere on the page.

<p align="center">
  <img src="docs/screenshots/pdf-editor.jpg" alt="NookBox PDF content editor showing a coastal field-notes page with an edited highlighted text line, right inspector, and page thumbnails" width="900">
</p>

> Text and image edits are rendered by covering the original area with the sampled background color and drawing the new content on top. Exported PDFs may retain legacy text in the underlying text layer, while on-screen rendering and printing reflect the edited content.

### Image Watermark: Add & Remove

Add tiled, centered, or corner text watermarks and logo watermarks with adjustable font size, rotation, color, opacity, and spacing. Remove watermarks from the full image or a brushed region using **Smart Lossless** restoration or **Inpaint Patch** for opaque overlays.

<p align="center">
  <img src="docs/screenshots/watermark.jpg" alt="NookBox Image Watermark toolbox showing a tiled red watermark preview and controls for type, text, color, font size, rotation, position, opacity, and tile spacing" width="900">
</p>

### Developer Toolbox: JSON, Folding, Desensitization, Diff, Encoding & More

The JSON editor now folds objects and arrays into clickable pills, jumps to `⌘F` matches, and desensitizes sensitive fields in one click. The Code / Text Diff view handles 2-way and 3-way comparisons with character-level highlights and conflict detection; Encoding, QR Code generator, and Code Convert round out the tabs.

<p align="center">
  <img src="docs/screenshots/toolbox.jpg" alt="NookBox JSON Editor with syntax highlighting, folding pills, search matches for NookBox, and AI Repair JSON" width="900">
  <br>
  <img src="docs/screenshots/diff.jpg" alt="NookBox 3-way code and text diff showing Left, Middle Base, and Right panes with inline highlights, diff results, and Prev/Next navigation" width="900">
</p>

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

### Preferences, Themes, Languages & In-App Self-Updater

Pin any panel on top, switch between Light / Dark / System themes, choose from **4 interface languages** (English, 简体中文, 日本語, 한국어), pick a custom menu bar icon, back up settings as JSON, and check for signed GitHub Releases updates right inside Settings — downloads are SHA-256 verified, and all preferences are preserved.

<p align="center">
  <img src="docs/screenshots/settings.jpg" alt="NookBox General preferences showing permissions, appearance, 4 languages, menu bar icon, and the v0.2.1 in-app self-updater" width="900">
</p>

## Install & get started

1. Download the DMG from the [latest release](https://github.com/youcanyoudonocannobb/NookBox/releases/latest) and drag **NookBox.app** into `/Applications`.
2. Launch NookBox and click its menu bar icon (or press `⌥A`) to capture. Grant **Screen Recording** permission when macOS prompts you.
3. Grant **Accessibility** permission if you use selection translation, automatic scrolling screenshots, or auto-paste at cursor.
4. For Finder context menu actions, open **Settings → Tools → Finder Actions**, click **System Settings**, and enable NookBox's Finder Sync extension. Grant **Full Disk Access** only if you want actions inside protected folders across your disk.

## Default global shortcuts

| Action | Default Shortcut |
| --- | --- |
| Capture region / window | `⌥A` |
| Capture & OCR | `⌥⇧O` |
| Capture & translate | `⌥T` |
| Clipboard history | `⌥V` |
| Translate clipboard | `⌥C` |
| Translate selected text | `⌥D` |
| Smart Launcher | `⇧Space` |

Every shortcut can be recorded or typed manually (including `Shift+Space`), and **11 additional actions** (pin, scroll capture, video/GIF record, toolbox, quick actions, etc.) can be assigned in **Settings → Shortcuts**. Press `Esc` to cancel a capture, leave recording drawing mode, or dismiss pinned images and floating panels.

## Privacy, storage & backups

- **Local by default**: OCR, QR scanning, clipboard history, screenshot history, screen recording, and audio capture run and stay on your Mac.
- **Automatic cleanup**: Screenshot and clipboard history automatically prune items older than **30 days** (configurable), and temporary cache files are pruned after **45 days**.
- **External translation**: Google Translate and optional AI Translation send only the text you explicitly translate to the selected endpoint. Apple Translation runs on device.
- **Safe backups**: Export or import JSON settings under **Settings → General → Configuration backup**. Backups intentionally exclude API keys, history, and macOS permissions.

## Development & feedback

Built with Swift 6, SwiftUI, and AppKit — zero third-party packages.
[Build, test & release guide](docs/BUILDING.md) · [Report an issue](https://github.com/youcanyoudonocannobb/NookBox/issues)
