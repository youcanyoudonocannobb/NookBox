<div align="center">
  <img src="docs/brand/trove.png" alt="Trove logo" width="104">
  <h1>Trove</h1>
  <p><strong>One native macOS menu bar toolkit for screenshots &amp; annotation, screen recording with audio &amp; live drawing, on-device OCR &amp; multi-engine translation, clipboard history, smart launcher, dual-runtime plugin center, live system monitoring with process, fan &amp; device controls, PDF / Markdown / watermark tools, Dock window previews, desktop organizing, and Finder super context menus.</strong></p>
  <p>
    <a href="README.md">简体中文</a> · <strong>English</strong>
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/Trove/releases/latest"><img src="https://img.shields.io/github/v/release/youcanyoudonocannobb/Trove?style=flat-square&color=0C6EF3" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple" alt="macOS 15+ Apple Silicon">
    <img src="https://img.shields.io/badge/Swift%206-AppKit%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6 AppKit and SwiftUI">
    <img src="https://img.shields.io/badge/Dependencies-Zero%203rd%20Party-10B981?style=flat-square" alt="Zero third-party dependencies">
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/Trove/releases/latest"><strong>Download Latest DMG</strong></a> ·
    <a href="#visual-tour">Visual Tour</a> ·
    <a href="#default-global-shortcuts">Shortcuts</a> ·
    <a href="docs/BUILDING.md">Build from Source</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="Trove recording demo: live pen, arrow, rectangle, and ellipse annotations drawn over a screen recording while the floating control bar shows audio toggles and a ticking timer" width="860">
</p>

> Earlier releases were named **PawShot** and **NookBox**. Trove migrates the existing settings directory and preferences automatically on first launch while preserving the bundle identifier, so your configuration and macOS permissions carry over seamlessly.
>
> *Documentation and feature details below reflect **Trove v0.4.3**.*

## Why Trove

Built purely with **SwiftUI and AppKit** (zero third-party Swift dependencies), Trove stays lightweight in your menu bar and replaces half a dozen single-purpose utilities:

| Module | What it does |
| --- | --- |
| **Menu Bar System Status & System Monitor** | Left-click the menu bar icon for a frosted-glass status panel (compact 12pt continuous corners, capturable like any window): live CPU, memory, disk, CPU/GPU/SSD temperatures, fan RPM, upload/download rates, uptime, Low Power Mode & battery/power row, and click-to-copy LAN IP. Built-in **Keep Awake** (30 min / 1 hour / 2 hours / indefinite with live countdown), **Optimize Memory** (optional auto-release at 75/80/85/90% with a 60s cooldown), and **One-Click Cleanup** (scans user caches, app logs, and temp files with a result banner). Native **Quick Device & System Controls**: a dedicated full-width **System Volume** slider (one-click mute toggle + CoreAudio output device switcher), **Wi-Fi** (toggle, status, copy local IP), **Bluetooth** (power toggle, one-click Bluetooth restart, connect/disconnect paired devices), **Input Source** switcher, and one-click **Activity Monitor** launch, alongside quick cards for **Lid-Closed Awake**, **Auto-Hide Menu Bar**, Dark/Light Mode, Desktop Icons, Dock, Lock Screen, Screen Saver, and Empty Trash. An optional menu bar readout shows Off / CPU + Temp / CPU + Memory / Network Speed / Compact Overview. The main window **System Monitor** tab has 10 modules — Overview, Memory (with a built-in collapsible **Process Manager** expanded by default: live search, sort by Memory/CPU/PID/Name, process inspector, copy PID, and protected SIGTERM/SIGKILL actions), CPU, GPU, Power, Fans, Keep Awake, Uninstaller (finds related caches/configs), Space Cleanup, and Disk Analyzer — plus **AppleSMC fan control** (Auto / Quiet 18% / Balanced 48% / Performance 82% / Custom) that asks for administrator authorization only when you click **Apply Mode**. Sampling runs only while visible, with zero idle overhead. |
| **Capture & Annotate** | Region drag or single-click window capture (Stage Manager friendly, can capture Trove Settings and its status panel too). Whole-window snapping by default, `Tab` toggles sub-element snapping with an on-screen hint, and a frozen-screen mode keeps external right-click menus capturable. Rectangle, Ellipse, Line, Single/Double Arrow, Pen, Highlighter, Numbered Callouts, Text (Plain / Outlined / Highlighted), Blur & Pixel Mosaic, Eyedropper. Click any mark to move, resize, or adjust exact `pt` size. Selection superpowers: `Space` pans while dragging, `Shift` locks a 1:1 square, `Option` resizes from center, `D` recalls the last region, `⌘A`/`F` selects the full display, scroll-wheel cycles overlapping windows, arrow keys nudge (and `⌥+Arrows` fine-tunes after selection), double-click outside copies, right-click outside cancels, and GPU-layer handles keep resizing smooth. The selection frame follows your accent color. Pin captures to desktop with scroll-to-zoom, hover opacity, and double-click/`Esc` dismiss. |
| **Screen Recording & Live Drawing** | Record any region as **MP4 with audio** or **GIF**. For MP4, **system audio** is on by default (Trove's own sounds are automatically excluded) and the floating bar offers independent **System Audio** and **Microphone** toggles — switch them before recording, while paused, or mid-recording with seamless audio/video concatenation and A/V sync. **Live drawing** lets you draw directly over the recording region while capturing: Pen, Arrow, Rectangle, Ellipse (`Shift` locks aspect ratio or 45° angles), 6 preset colors, 3 stroke widths, Undo/Redo, and Clear. Strokes are recorded straight into the MP4/GIF without stealing focus; click the active tool again or press `Esc` to return to click-through mode. Streamlined draggable control bar with pause/resume, cancel, and finish & copy. |
| **Scrolling Long Screenshots** | Capture long content automatically, manually, or by **holding `S` to scroll**, with a live stitched preview. 30 FPS streaming capture with a bridge buffer keeps fast flicks continuous; stitching tolerates overlay scrollbars, thin fixed headers, and flashing borders, and a dedicated remote-desktop mode supports Windows App, ToDesk, UU Remote, Screen Sharing/VNC, Parsec, RustDesk, AnyDesk, TeamViewer, Sunlogin, Citrix, and Horizon. |
| **On-Device OCR & QR** | Local Vision-powered **Text OCR**, **Table OCR** (Markdown copy + CSV export), **Formula OCR** (LaTeX), and **QR Code** detection with a draggable result popover and one-click browser open. Press `⌥S` for **silent OCR**: recognized text goes straight to the clipboard while a compact non-activating HUD shows progress and character count. A 3-stage fallback pipeline keeps recognition reliable on small or unusual captures. |
| **Multi-Engine Translation** | Pick from **Google → Youdao → Baidu → Tencent → AI Translation → Apple on-device** per translation. AI providers cover `OpenAI Chat`, `OpenAI Responses`, `Claude Messages`, `Claude Messages Bearer`, and `Gemini`, with one-click config import from **Magpie** / **Claude Code (CC Switch)** and automatic model fetching. Youdao, Baidu, and Tencent credentials are stored encrypted in local `ai-keys.json`. Auto language detection, 8 target languages (default follows system), line-break merging, **in-place image translation** with progressive batch rendering, screenshot/clipboard/text translation, and a pinnable **selection translation popup** (works across native and Electron apps). |
| **Smart Launcher (`⇧Space`)** | Draggable, pinnable Spotlight-style launcher that follows the display under your pointer, with **Space-triggered Mode Tags**. Search apps (English / Chinese / Pinyin / initials like `wx` → WeChat) with live discovery of newly installed or downloaded `.app` bundles; search and open any active **built-in native plugin** or installed **Web plugin** in its own standalone window (e.g. `md`, `json`, `xtjc`, `regex`, `timer`); search local files with `/` (Spotlight + directory scan) or jump to a path; **open any URL, domain, or `localhost:3000` directly in your default browser** (with a dedicated `web` mode and saved Quick URL bookmarks); generate 5 variable-naming styles (`xt`/`dt`/`snake`/`kebab`/`const`, Chinese → English automatic); convert colors (`#HEX`/`rgb`/`hsl`) or open the pixel-grid **screen color picker** (`color` / `取色` / `qs`); convert Unix timestamps (`ts`); **convert text case & Chinese RMB uppercase** (`case`/`dx`/`xx`, auto-previews clipboard when empty); encode/decode (`b64`/`url`/`uni`/`hex`); generate random test data (`random`, 12 generators); check local `ip`; **search macOS System Settings** (Wi-Fi, Bluetooth, Network, VPN, Battery, Displays, Appearance/Dark Mode, Keyboard, Trackpad, Sound, Accessibility, Login Items & Extensions, Time Machine…) plus Privacy & Security deep links (Screen Recording, Accessibility, Automation, Full Disk Access, Firewall…) and third-party `.prefPane` extensions using Chinese, English, Pinyin, initials, or synonyms (prefixes `系统设置 …` / `settings …`, `⌘1`–`⌘9` jumps straight there); run power/session actions (Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, Screen Saver, Empty Trash); and auto-paste results into the active cursor. |
| **Developer Toolbox: JSON, Markdown, Diff, Encoding, QR & Code Convert** | **JSON Editor** with syntax highlighting, format, minify, sort keys (asc/desc), strip comments, escape/unescape, and `⌘F`/`⌘G` incremental search (full-width/half-width punctuation & case-insensitive). **Native folding** for `{…}` objects and `[…]` arrays via gutter chevrons, clickable `⋯ N items / N fields` pills, collapse/expand all, and auto-unfold on search hit or edit. **One-click desensitization** masks phone numbers, ID numbers, emails, bank cards, IPv4 addresses, tokens/secrets/passwords, names, and addresses, plus **AI JSON repair**. **Markdown Studio** with split live preview, formatting toolbar, outline TOC, local `.md` open/save (`⌘S`), and HTML/PDF export. **Code / Text Diff** supports 2-way and 3-way full-width side-by-side views, character-level inline highlights, diff summaries, **Prev / Next** navigation, click-to-focus rows, a **Diffs Only** filter, and 3-way conflict detection. **Encoding** covers Base64 (incl. URL-safe & JWT), URL, Unicode, and Hex; **QR Code** generator with customizable styles; **Code Convert** handles JS ↔ TS, Java ↔ Go, Python, Swift, and JSON data models. |
| **Dual-Runtime Plugin Center (Native + Web)** | Unified **Plugin Center** managing **16 built-in native plugins** (all 7 Toolbox tools, **Identity, Company & Address Studio**, Clipboard, Quick Actions, Text Translation, Color Picker, System Monitor with Process Manager, Dock Preview, Menu Bar Collapse, Desktop Organizer) and **8 offline built-in Web plugins** (Regex Lab, Cron Studio, JWT Inspector, Focus Timer, Sticky Notes, Unit & Base Converter, SVG Studio, World Clock) plus local `.nookplugin`/`.zip`/`.html` import and remote URL install. Toggle native modules on demand with live background-service sync, search any active plugin in Launcher, and run multiple plugins side by side in independent pinnable windows. |
| **PDF & Image Watermark Toolbox** | **PDF**: convert files and images to PDF; rotate, reorder, delete, merge, extract pages, add text annotations and watermarks, and edit metadata. **PDF content editing**: click any detected text line to edit content, size, color, bold, or italic; click any image to replace, drag to move, proportionally resize, switch aspect-fit / fill-crop, or delete; insert new text and images on any page with live canvas preview, right-hand inspector, synced thumbnails, and unified undo snapshots. **Image Watermark**: add custom text watermarks (tiled, centered, corners) or logo watermarks with font size, rotation, color, opacity, and tile spacing; remove watermarks with **Smart Lossless** (anti-aliasing halo sweep, colored watermark detection, and dual-polarity drop-shadow cleanup) or **Inpaint Patch** (adaptive 2px halo guard + multi-grid harmonic base + PatchMatch exemplar texture synthesis) across the full image or a brushed region; paste images directly or pick from clipboard images. |
| **Quick Actions & Clipboard History** | **Quick Actions** with a built-in **Case Converter** (UPPER/lower/Title/Sentence/Swap + Chinese RMB uppercase), 12 random data generators, and custom `${var}` templates (including regex variables) that can auto-paste into the active app. **Clipboard History (`⌥V`)** with text/type filters, search, a dedicated **Pinned** tab with live counts, cursor auto-paste, and 45-day default retention (1/3/7/15/30/45 days). Hover a row to preview the full text or an image/video/GIF preview, and pin entries (`⌘P`, row button, or context menu) to keep them on top and protected from automatic cleanup and history limits. |
| **Dock Window Preview** | Hover any Dock icon (bottom, left, right, or auto-hidden Dock) for live ScreenCaptureKit window thumbnails. Click a thumbnail to switch to or restore a minimized window, use the card’s hover controls to close, minimize, or fullscreen, or quit the app from the card header — with configurable hover delay, thumbnail size, minimized-window visibility, and control display. |
| **Desktop Organizer** | A non-destructive 8-category board for desktop files: filter, collapse groups, double-click to open, reveal in Finder, or move to Trash. Map external folders as workspaces, archive loose desktop items into categorized subfolders with one-click **Undo**, toggle system desktop icons, and park a draggable translucent orb on screen edge that remembers its position; the board follows the orb live. |
| **Menu Bar Icon Collapse** | Dual-engine menu bar collapsing for macOS ≤ 26 and macOS 27+: macOS 27+ pairs a `<` / `>` arrow control with the Trove icon (click to collapse or expand icons to its left, right-click for options, auto re-collapse after a chosen delay); macOS ≤ 26 uses a native separator item. While collapsed, Trove watches hidden messaging apps (WeChat, Feishu/Lark, QQ, DingTalk, WeCom, Slack, Telegram, Discord, Teams, Mail, Messages) via a 3-source unread check and shows a red dot on the arrow with app names and counts in the tooltip and menu. |
| **Finder Super Context Menu** | Native Finder extension (`PawShotFinder`) with colorful tile icons, 1- or 2-level menu depth: **17 new-file templates** (`.txt`, `.md`, `.rtf`, valid `.docx`/`.xlsx`/`.pptx`, `.json`, `.yaml`, `.xml`, `.csv`, `.sql`, `.html`, `.css`, `.js`, `.ts`, `.py`, `.sh`) and **new file with a custom extension**; **6 archive formats** (`ZIP`, `TAR.GZ`, `7Z`, `TAR.XZ`, `TAR.BZ2`, `TAR`) + safe extract; Copy To / Move To favorite folders, **Cut & Paste Cut Items**, **Send Alias to Desktop**, **AirDrop**, and **New Folder from Name**; **File Info panel** (with live MD5 / SHA-256 checksums and one-click copy), **Custom File/Folder Icons** (7 colored presets, custom image/icon, and restore default), **Grant Write Permission** (recursively clears read-only flags and locks), **Hide/Unhide Selected Items**, **Toggle File Extension**, and **Smart Garbled Filename Repair** (auto-detects GB18030/GBK/UTF-8/Shift-JIS/Big5 with preview); plus Permanent Delete (with protected-path guard), Open With custom apps, Copy Path/Name, Open in Terminal, and Show/Hide Hidden Files. |
| **Preferences, Accent Colors, Languages & Self-Updater** | **Seven settings tabs** (General, Shortcuts, OCR & Translate, Capture & History, Tools, **Plugins**, System Monitor — with System Monitor auto-hidden if its native plugin is disabled). Horizontal bars across the app support direct mouse-wheel scrolling without holding `Shift`. **7 accent presets** (Blue, Teal, Emerald, Amber, Coral, Rose, Purple) plus a custom color wheel and Hex input, applied live to the main window, menu bar panel, pickers, and selection frame. Light / Dark / System appearance, **4 interface languages** (简体中文, English, 日本語, 한국어; language, appearance, and default translation target follow the system by default), custom menu bar icon, Always-on-Top panels, JSON configuration backup import/export (excluding API keys, history, and macOS permissions), and an in-app self-updater with 4-way parallel HTTP Range downloads, mirror racing, GitHub API SHA-256 digest verification, 30-minute ETag background checks (plus startup retry, wake, and menu-open checks), and synchronized update red-dot badges on the menu bar icon (macOS 27 compatible), status panel banner, and Settings General tab. |

## Visual tour

### Live Recording with Audio & Live Drawing

Hit record on any region and annotate in real time while recording. The floating control bar shows the timer, System Audio and Microphone toggles, Pause/Resume, Cancel, and Finish & Copy; the drawing tray switches between Pen, Arrow, Rectangle, and Ellipse with 6 colors, 3 widths, Undo/Redo, and Clear. Hold `Shift` to lock square/ellipse proportions or 45° arrow angles, and press `Esc` (or click the active tool) to hand the mouse back to the app you are recording.

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="Animated demo of Trove live drawing during recording: pen underline, ellipse, arrow, rectangle, ellipse, and check mark appear over a recorded page as the timer ticks" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/recording.jpg" alt="Trove recording in progress: annotated article area with the floating control bar below showing MP4 timer, system audio, microphone, and live drawing tools" width="900">
</p>

### System Status Panel, Quick Device Controls & Process Manager

Click the menu bar icon for a live status panel with a dedicated system volume slider & output switcher, Wi-Fi, Bluetooth (power, restart, and paired device toggle), and Input Source quick controls alongside Keep Awake, Optimize Memory, and One-Click Cleanup; or open the **System Monitor** tab for a full hardware dashboard and **Memory Process Manager** (search, multi-column sort, inspector, copy PID, terminate, and force kill). Fan modes use AppleSMC and only request administrator authorization when you apply a mode.

<p align="center">
  <img src="docs/screenshots/demo-system-monitor.gif" alt="Animated demo of Trove System Monitor cycling through Overview, CPU, Memory, Fans, Power, and GPU sections" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/system-status.jpg" alt="Trove menu bar System Status panel showing CPU, memory, disk, temperatures, fan speed, network rates, uptime, Keep Awake, Optimize Memory, One-Click Cleanup, and quick system controls" width="360">
  <br>
  <img src="docs/screenshots/system-monitor.jpg" alt="Trove System Monitor Overview with sidebar modules, live metric cards, Quick System Controls, live network rates, and menu bar readout selector" width="900">
  <br>
  <img src="docs/screenshots/fan-control.jpg" alt="Trove Fans module with RPM gauge, Control Mode picker (Auto, Quiet, Balanced, Performance, Custom), Apply Mode button, and core temperature sensor grid" width="900">
</p>

### Capture & Annotate

From region selection to a finished, annotated screenshot: selection interactions stay out of your way, and any annotation can be re-selected, moved, resized, or fine-tuned in `pt`.

<p align="center">
  <img src="docs/screenshots/demo-annotate.gif" alt="Trove annotation demo: highlight, rectangle, arrow, numbered callouts, text label, and blur mosaic added to a capture" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/annotation-editor.jpg" alt="Trove annotation editor with numbered callouts, arrow, rectangle highlight, text label, blur mosaic, and annotation toolbar" width="900">
</p>

### Clipboard History: Previews & Pinned Tab

Open the clipboard panel with `⌥V` to search, filter by type, and preview entries before pasting. The **Pinned** tab keeps important items at the top with live counts; hover for full-text or media previews, press `⌘P` to pin, and double-click to auto-paste at your cursor.

<p align="center">
  <img src="docs/screenshots/clipboard.jpg" alt="Trove Clipboard panel with All, Pin, Text, Image, GIF, Video, and File filter tabs, search field, pinned items, image entry with thumbnail, and hover previews" width="720">
</p>

### Smart Launcher: Mode Tags, Plugins, Variable Naming & System Settings Search

Press `⇧Space`, type a trigger followed by `Space` to lock a Mode Tag, then press `Return` (or `⌘1`–`⌘9`) to copy and auto-paste at your cursor. In addition to apps, files, URLs, and System Settings, you can search and launch any enabled native or Web plugin in its own standalone window.

<p align="center">
  <img src="docs/screenshots/demo-launcher.gif" alt="Trove Smart Launcher animated demo cycling through variable naming, color conversion, Base64 encode/decode, and timestamp conversion" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/launcher.jpg" alt="Trove Smart Launcher generating five variable naming styles for coastal trail" width="900">
  <br>
  <img src="docs/screenshots/launcher-settings.jpg" alt="Trove Smart Launcher searching macOS System Settings for privacy, listing Privacy & Security panes with ⌘1–⌘5 shortcuts" width="900">
</p>

| Input | What happens |
| --- | --- |
| `xt ` + `coastal trail` | Generates `coastalTrail`, `CoastalTrail`, `coastal_trail`, `coastal-trail`, `COASTAL_TRAIL` (translates Chinese to English automatically) |
| `md` / `json` / `xtjc` / `regex` / `timer` | Searches and opens any enabled built-in native plugin or installed Web plugin in an independent window |
| `#0C6EF3` or `color ` / `取色` / `qs` | Live color swatch + instant `HEX` / `RGB` / `HSL` conversion; the color commands open a pixel-grid screen picker that copies `#HEX` |
| `github.com` / `localhost:3000` | Opens the URL or local dev server in your default browser (`web` mode includes saved Quick URLs) |
| `b64 ` / `url ` / `uni ` / `hex ` | Live encode & decode in place |
| `ts ` + timestamp or date | Converts 10/13-digit Unix timestamps, ISO 8601 (UTC), and local time |
| `random ` / `ip` | Generates names, emails, phones, addresses, IDs, UUIDs, passwords, or reads local IPv4/IPv6 |
| `/ ` + keyword or path | Searches local files via Spotlight + directory scan, or jumps directly to a path in Finder |
| App name / Pinyin / initials | Launches apps directly (e.g., `wx` → WeChat), including apps installed or downloaded while Trove is running |
| `settings wifi` / `系统设置 键盘` / `隐私` | Searches macOS System Settings panes, Privacy & Security deep links, and third-party `.prefPane`s by Chinese, English, Pinyin, initials, or synonyms; `⌘1`–`⌘9` jumps straight there |
| Power & session actions | Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, Screen Saver, and Empty Trash |

### PDF Conversion & Content Editing

Convert files and images into PDF, rearrange pages, and edit content in place. Click text to change its wording, size, color, bold, or italic; click an image to replace, move, proportionally scale, switch fit/fill crop, or delete; and insert new text or images anywhere on the page.

<p align="center">
  <img src="docs/screenshots/pdf-editor.jpg" alt="Trove PDF content editor showing a coastal field-notes page with an edited highlighted text line, right inspector, and page thumbnails" width="900">
</p>

> Text and image edits are rendered by covering the original area with the sampled background color and drawing the new content on top. Exported PDFs may retain legacy text in the underlying text layer, while on-screen rendering and printing reflect the edited content.

### Image Watermark: Add & Remove

Add tiled, centered, or corner text watermarks and logo watermarks with adjustable font size, rotation, color, opacity, and spacing. Remove watermarks from the full image or a brushed region using **Smart Lossless** restoration or **Inpaint Patch** for opaque overlays.

<p align="center">
  <img src="docs/screenshots/watermark.jpg" alt="Trove Image Watermark toolbox showing a tiled red watermark preview and controls for type, text, color, font size, rotation, position, opacity, and tile spacing" width="900">
</p>

### Developer Toolbox & Dual-Runtime Plugin Center

The Toolbox brings together a **JSON Editor** (collapsible pills, `⌘F` match navigation, one-click desensitization, AI repair), **Markdown Studio** (split live preview, formatting toolbar, outline TOC, HTML/PDF export), **2-way & 3-way Diff**, **Encoding**, **QR Code generator**, **Code Convert**, and **PDF / Watermark** tools. Everything is unified in the **Plugin Center** alongside **8 offline built-in Web plugins**, local `.nookplugin`/`.zip`/`.html` import, and URL installation — each plugin launches in its own independent pinnable window.

<p align="center">
  <img src="docs/screenshots/toolbox.jpg" alt="Trove JSON Editor with syntax highlighting, folding pills, search matches for Trove, and AI Repair JSON" width="900">
  <br>
  <img src="docs/screenshots/diff.jpg" alt="Trove 3-way code and text diff showing Left, Middle Base, and Right panes with inline highlights, diff results, and Prev/Next navigation" width="900">
</p>

### On-Device Table, Formula & Text OCR

Keep the source capture on the left while Trove reconstructs structured tables on the right. Switch between **Text**, **Table**, and **Formula** modes, copy Markdown, or export CSV. For a quick grab, `⌥S` runs silent OCR straight into your clipboard and shows a small HUD instead of opening the workspace.

<p align="center">
  <img src="docs/screenshots/table-ocr.jpg" alt="Trove Table OCR with the source capture on the left and reconstructed 3-column table on the right" width="900">
</p>

### Multi-Engine & In-Place Translation

Switch between **Google Translate**, **Youdao**, **Baidu**, **Tencent**, custom **AI providers**, and **Apple Translation** on the fly. Supports auto language detection, 8 target languages, line-break merging, in-place image translation, and a floating selection-translation popup.

<p align="center">
  <img src="docs/screenshots/translate.jpg" alt="Trove Translation workspace showing Google, Apple, and AI engines side by side" width="900">
</p>

### Accent Colors, Preferences & In-App Self-Updater

Recolor Trove live with 7 accent presets or a custom color wheel and Hex input. Settings covers General, Shortcuts, OCR & Translate, Capture & History, Tools, Plugins, and System Monitor; pin any panel on top, switch between Light / Dark / System themes, choose from **4 interface languages**, pick a custom menu bar icon, back up settings as JSON, and check for signed GitHub Releases updates right inside Settings — downloads are SHA-256 verified, pending updates display a red dot across the menu bar icon, status panel banner, and Settings General tab, and all preferences are preserved.

<p align="center">
  <img src="docs/screenshots/demo-accent.gif" alt="Animated demo of Trove accent colors cycling through Blue, Teal, Emerald, Amber, Coral, Rose, and Purple across the Settings window" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/settings.jpg" alt="Trove General preferences showing permissions, appearance, interface language, accent color picker, menu bar icon options, menu bar icon collapse settings, and configuration backup" width="900">
</p>

## Install & get started

1. Download the DMG from the [latest release](https://github.com/youcanyoudonocannobb/Trove/releases/latest) and drag **Trove.app** into `/Applications`.
2. Launch Trove and click its menu bar icon (or press `⌥A`) to capture. Grant **Screen Recording** permission when macOS prompts you.
3. Grant **Accessibility** permission if you use selection translation, automatic scrolling screenshots, auto-paste at cursor, or collapsed-app unread badges.
4. For Finder context menu actions, open **Settings → Tools → Finder Actions**, click **System Settings**, and enable Trove's Finder Sync extension. Grant **Full Disk Access** only if you want actions inside protected folders across your disk.
5. For toggling Bluetooth or connecting paired Bluetooth devices from the Status Panel, grant **Bluetooth** permission when macOS prompts on first use.

> Left-click the menu bar icon for the System Status panel; right-click (or Ctrl-click) for the classic tools menu. Fan modes, **Lid-Closed Awake**, and **Auto-Hide Menu Bar** request administrator authorization only when you apply them.

## Default global shortcuts

| Action | Default Shortcut |
| --- | --- |
| Capture region / window | `⌥A` |
| Silent OCR to clipboard | `⌥S` |
| Capture & translate | `⌥T` |
| Clipboard history | `⌥V` |
| Translate clipboard | `⌥C` |
| Translate selected text | `⌥D` |
| Smart Launcher | `⇧Space` |

Every shortcut can be recorded or typed manually (including `Shift+Space`), and **21 additional actions** (scroll capture, MP4/GIF recording, screen color picker, Markdown Studio, PDF tools, QR generator, image watermark, code converter, menu bar collapse toggle, Dock preview toggle, Desktop Organizer, and more) can be assigned in **Settings → Shortcuts** through the searchable Add Shortcut picker. Press `Esc` to cancel a capture, leave recording drawing mode, or dismiss pinned images and floating panels.

## Privacy, storage & backups

- **Local by default**: OCR, QR scanning, clipboard history, screenshot history, screen recording, audio capture, offline plugins, and system monitoring run and stay on your Mac.
- **Automatic cleanup**: Screenshot history, recording drafts, and temporary caches automatically prune after **3 days** by default (configurable 1–365 days). Clipboard history keeps **45 days** by default (1/3/7/15/30/45 days); pinned entries are never auto-cleaned.
- **External translation**: Google, Youdao, Baidu, Tencent, and optional AI Translation receive only the text you explicitly translate to their endpoints. Apple Translation runs on device.
- **Safe backups**: Export or import JSON settings under **Settings → General → Configuration backup**. Backups intentionally exclude API keys, history, and macOS permissions.

## Development & feedback

Built with Swift 6, SwiftUI, and AppKit — zero third-party packages.
[Build, test & release guide](docs/BUILDING.md) · [Report an issue](https://github.com/youcanyoudonocannobb/Trove/issues) · [简体中文 README](README.md)
