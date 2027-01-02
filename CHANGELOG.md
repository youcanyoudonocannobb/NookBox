# Changelog

All releases include both Chinese (`中文`) and English (`English`) notes.

## [v0.4.5] - 2027-01-02

### 中文

#### 单进程内存深度压缩 & 空闲自动重置
- **冷启动静默常驻再降至 ~23 MB**：
  - 修复启动台（`QuickToolView`）本地键盘监听闭包强捕获导致的真实内存泄漏（每次呼出启动台不再残留 `_NSLocalEventObserver` 与条目状态）。
  - 主设置窗改为首次打开时懒创建，关闭时与启动台、提示浮窗一并彻底销毁底层 `NSWindow`/`NSPanel`，即时归还约 **7.4 MB** 的 WindowServer 离屏窗口缓冲。
  - 新增 48 KB 零脏页只读静态汉字拼音表（`HanziPinyinTable`），替换启动台、插件搜索、系统设置搜索与变量命名中的 `libicucore` 音译器调用，避免将 2–3 MB 的 `icu::UnicodeSet` 永久加载进内存且搜索提速。
  - 禁用 `URLCache.shared` 内存缓存、按需构建菜单栏右键菜单、将状态面板应用图标缓存为 32pt 缩略图，并缩短启动台本地文件索引空闲回收至 20 秒。
  - 升级全区二次内存回收（`MemoryReclaimer.relieveAllMallocZones()`），遍历全部已注册 malloc zone 并在关窗后执行 2 秒 / 10 秒两轮空闲页归还。
- **空闲自动压缩高内存（可在「设置 → 通用」开关）**：当所有窗口、桌面贴图、录屏、保持唤醒与后台任务均已结束、键鼠空闲满 **45 秒** 且物理内存超过 **45 MB** 时，自动在后台无感静默重置回 **~23 MB**（不抢焦点、不弹窗，无缝保留剪贴板状态与更新提醒红点）。

#### 截图快捷键极速响应 & 标注热键修复
- **消除截图全局快捷键（`⌥A` / `⌥S` / `⌥T`）偶发卡顿**：
  - Carbon 全局热键回调改为在主线程零延迟同步分发；`persistCurrent()` 改为仅在当前记录存在未保存改动时才写盘，消除按热键时的主线程同步 JSON 写盘阻塞。
  - 仅在刚隐藏 Trove 自身编辑器时才等待外部窗口焦点稳定，消除从桌面/菜单栏/聚焦面板触发截图时误触发的 200ms 延迟。
  - `SCShareableContent` 改为 `onScreenWindowsOnly: true`（窗口枚举耗时减半），3 次 `CGWindowListCopyWindowInfo` 合并为单次扫描，冻结超时兜底从 2.5 秒收紧至 0.9 秒。
- **修复截图标注中快捷键失灵**：
  - 截图遮罩激活且非文本编辑态时，直接零延迟响应 `⌘Z`（撤销标注）、`⇧⌘Z` / `⌘Y`（重做）、`⌘C`（完成并复制）、`⌘S`（导出保存），不再被主菜单或样式气泡吞掉。
  - 修复点击标注工具栏按钮或关闭颜色/粗细/序号气泡后 `firstResponder` 脱离画布导致 `1–8` / `V` / 回车 / 方向键失灵的问题。

### English

#### Single-Process Memory Compression & Idle Auto-Reset
- **Cold Quiet Footprint Reduced to ~23 MB**:
  - Fixed a real retain-cycle memory leak in Launcher (`QuickToolView`) caused by `NSEvent.addLocalMonitorForEvents` strongly capturing view state (`leaks` verified at 0).
  - Made the main Settings window lazily created and fully deallocated on close alongside Launcher and toast panels, immediately reclaiming ~7.4 MB of unmapped WindowServer backing surfaces.
  - Added a 48 KB read-only zero-dirty-RAM CJK Pinyin table (`HanziPinyinTable`) replacing `libicucore` `.mandarinToLatin` / `.stripDiacritics` transforms across Launcher, Plugin search, System Settings search, and variable naming—avoiding permanent 2–3 MB `icu::UnicodeSet` loading while speeding up lookups.
  - Disabled `URLCache.shared` in-memory caching, deferred `statusMenu` creation until first right-click/Tools tap, cached a 32pt thumbnail of the app icon in the status popover, shortened Launcher file-index idle release to 20s, and upgraded post-close trimming to two-pass all-zone `malloc_zone_pressure_relief`.
- **Auto-Reset High Idle Memory (Toggleable in Settings → General)**: When all windows, pinned screenshots, captures, recordings, keep-awake assertions, and background jobs are inactive, keyboard/mouse HID idle time reaches **45s**, and physical footprint exceeds **45 MB**, Trove silently resets back to **~23 MB** in the background without stealing focus or losing clipboard/update state.

#### Snappier Screenshot Hotkeys & In-Capture Shortcut Fixes
- **Eliminated Occasional Screenshot Hotkey Stalls (`⌥A` / `⌥S` / `⌥T`)**:
  - Dispatched Carbon global hotkeys synchronously on the main thread and skipped unnecessary synchronous `persistCurrent()` JSON disk writes when no record fields changed.
  - Restricted the 200ms external focus-settle wait to cases where Trove just hid its own active editor/overlay, avoiding stalls when capturing from Desktop, Menu Bar, or Spotlight.
  - Switched `SCShareableContent` queries to `onScreenWindowsOnly: true`, consolidated three `CGWindowListCopyWindowInfo` calls into a single pass, and tightened the freeze fallback watchdog from 2.5s to 0.9s.
- **Fixed In-Capture Annotation Shortcuts**:
  - Handled `⌘Z` (Undo), `⇧⌘Z` / `⌘Y` (Redo), `⌘C` (Confirm & Copy), and `⌘S` (Export) directly during screenshot annotation whenever no text field is focused, preventing main-menu or style-popover interception.
  - Automatically restored first responder to `canvas` on keyDown in `ScreenRegionEditorPanel` after clicking SwiftUI toolbar controls or dismissing style popovers so `1–8`, `V`, Return, Delete, and arrow keys never stop working.

## [v0.4.4] - 2026-12-31

### 中文

#### 菜单栏控制中心焕新 & 浮窗交互升级
- **全新毛玻璃控制中心布局**：重构菜单栏下拉状态面板（344pt 宽、20pt 连续圆角、浅/深色自适应玻璃卡片）：顶部 CPU / 内存 / 磁盘采用左对齐数值卡片与 3.5pt 胶囊进度条；中段统一整合 CPU/GPU 温度、风扇、实时网速、局域网 IP、内存自动释放阈值与状态栏格式切换；2×2 设备状态卡片支持 Wi-Fi、蓝牙、输入法与保持唤醒一键展开原生菜单；音量条采用粗胶囊滑块搭配右侧独立 `[百分比 >]` 输出设备切换胶囊；内联维护条与 4×2 快捷操作磁贴及极简底栏一目了然。
- **彻底修复浮动面板下拉菜单与首击丢失**：将状态面板中最后两个 SwiftUI `Menu`（`>75%` 内存自动释放阈值与状态栏图标）及划词翻译语言选择器全部替换为原生 AppKit `NSMenu` 触发器，同步锚点绑定并增加点击位置兜底，恢复胶囊外观与首击 100% 响应；同步为桌面整理、Dock 窗口预览、截图工具栏与权限引导浮窗补齐首击穿透（`acceptsFirstMouse`）。

#### 内存准确性与轻量化深度优化
- **与 macOS 活动监视器一致的内存计算**：将系统内存占用公式由 `active_count + wired + compressed` 修正为与活动监视器一致的 `(internal - purgeable) + wired + compressed`（应用内存 + 联动内存 + 已压缩），消除缓存文件重复计入导致的数据偏差与堆叠条溢出。
- **静默常驻内存降至 ~28 MB**：移除启动时调用 `MTLCreateSystemDefaultDevice()` 导致的 Metal/GPU 驱动提前初始化，改为 IOKit 按需读取 GPU 型号；`IOHIDEventSystemClient` 改为首次测温懒初始化；启动台索引懒加载并新增「启动时打开主窗口」设置（默认关闭，安静常驻菜单栏）；重构缓存/日志清理扫描与磁盘/卸载器目录统计为 O(1) 流式 `autoreleasepool` 枚举并在完成后立即释放空闲页，消除 64 MB 峰值与堆碎片；后台菜单栏/自动释放内存轮询改为按需轻量采样，仅在面板打开时读取风扇/电池/完整传感器。

#### 截图体验、截图翻译与光标修复
- **截图标注与选区增强**：支持在工具栏直接调整下一个序号并在画布双击内联修改任意序号（高对比胶囊输入框、多位数自适应字号与浅底深字）；恢复工具栏「移动选区」按钮及 `V` / 空格拖动移动选区；悬停按钮提示同步显示快捷键徽标；修复长时间停留后取消或完成截图偶发闪黑屏的问题。
- **截图翻译左右对照视图**：截图翻译窗口左侧默认展示可缩放原图（支持一键切换「原图 / 原文」），右侧展示译文。
- **全应用光标异常修复**：修复截图框选离开选区或悬停工具栏仍残留十字光标、离开文本框/Markdown 编辑器仍残留 I-beam 编辑光标等问题。

#### 全面代码审计、稳定性与安全修复
- 修复 PDF 编辑器 `CGPDF` 非托管内存泄漏及图片编码缓存键冲突（改用 SHA-256）；修复访达扩展空路径数组越界、`AppUpdater` 子进程管道死锁、应用卸载器路径穿越与插件安装符号链接逃逸、`NSColor.redComponent` 色彩空间崩溃、`PluginWebView` 循环引用、录屏暂停死锁、`ImageWatermarkEngine` 静态数据竞争；优化无标注截图零拷贝输出、马赛克局部裁剪模糊、编辑器窗口销毁释放与文本样式增量更新。

### English

#### Redesigned Menu Bar Control Center & Single-Click Floating Panels
- **Frosted Glass Control Center**: Rebuilt the menu bar popover (`344pt` wide, `20pt` continuous corners, adaptive light/dark glass cards) featuring left-aligned CPU / Memory / Disk cards with `3.5pt` capsule progress bars, a unified thermal/fan/network/IP telemetry island, `2×2` interactive status cards (Wi-Fi, Bluetooth, Input Source, Keep Awake), a thick capsule volume slider paired with an output-device percentage pill, an inline maintenance strip, `4×2` quick action tiles, and a minimal footer.
- **Eliminated Dropped Clicks in Floating Panels**: Replaced the remaining SwiftUI `Menu` / `Picker(.menu)` controls inside non-activating panels (`>75%` auto-release threshold, menu bar format toggle, and Selection Translation language selectors) with native AppKit `NSMenu` triggers using synchronous passthrough anchors and mouse-location fallbacks; enabled `acceptsFirstMouse` across Desktop Organizer, Dock Preview, Capture Toolbar, and Permission Companion panels.

#### Accurate System Memory Reporting & Ultra-Low Footprint (~28 MB Idle)
- **Activity Monitor-Aligned System Memory Formula**: Updated memory accounting from `active_count + wired + compressed` to macOS Activity Monitor's exact `(internal - purgeable) + wired + compressed` (App Memory + Wired + Compressed), eliminating file-cache double-counting in both the percentage readout and the Memory tab stacked bar.
- **Reduced Idle Footprint to ~28 MB**: Removed eager `MTLCreateSystemDefaultDevice()` initialization at launch (replaced by lazy IOKit GPU model lookup), lazily initialized `IOHIDEventSystemClient`, lazy-loaded `LauncherIndex`, added an "Open main window on launch" toggle (off by default for quiet menu bar startup), rewrote cleanup/disk/uninstaller scanners into O(1) streaming per-file `autoreleasepool` passes with immediate `malloc_zone_pressure_relief`, and switched background menu-bar/auto-release polling to lightweight on-demand sampling.

#### Screenshot UX, Translation Layout & Cursor Fixes
- **Editable Sequence Numbers & Selection Moving**: Added toolbar `#1` counter editing and double-click high-contrast inline editing on canvas; restored the Move Selection tool (`V` / Space+Drag); added keyboard shortcut badges to annotation toolbar hover chips; fixed intermittent black flashes when cancelling or confirming long screenshot sessions.
- **Side-by-Side Screenshot Translation**: Left pane now defaults to the zoomable original screenshot (with a quick Original Image / Source Text toggle) alongside the translated output on the right.
- **App-Wide Stuck Cursor Fixes**: Eliminated stale crosshair/I-beam/hand cursors when moving off screenshot selections, onto toolbars, or out of text/Markdown editors.

#### Full Codebase Audit, Reliability & Security Hardening
- Fixed unmanaged `CGPDF` leaks and `PDFImageCodec` cache key collisions (SHA-256), Finder extension empty-path crash, `AppUpdater` pipe deadlock, `AppUninstaller` path traversal and `PluginManager` symlink escape, `NSColor.redComponent` colorspace crash, `PluginWebView` retain cycle, `ScreenRecorder` pause deadlock, and `ImageWatermarkEngine` static data race; optimized unannotated capture zero-copy export, cropped mosaic blur, editor teardown, and text editor style diffing.

## [v0.4.3] - 2026-12-31

### 中文

#### 内存与运行效率深度优化
- **消除启动台应用扫描导致的 `CFBundle` 全局缓存常驻与堆碎片**：重构应用与偏好设置面板扫描逻辑，移除逐包调用 `Bundle(url:)`，改为 `autoreleasepool` 内直读 `Contents/Info.plist`、单次解析 `InfoPlist.loctable` 并静态复用正则，同时错峰延迟启动监听，实测启动态物理内存直降约 **30%**（堆碎片减半）。
- **降低后台目录监听无效开销 & 启动台文件索引空闲回收**：`~/Downloads` 与 `~/Desktop` 监听改为仅对比顶层 `.app` 签名，平时保存截图/文档不再触发全量应用重扫；启动台关闭空闲 60 秒后自动清空 `localFiles` 缓存并在下次呼出时后台刷新。
- **窗口与重度工具关闭后自动紧缩内存**：主设置窗、工具箱、剪贴板、启动台、状态面板、划词翻译、录屏/长截图与插件窗关闭 2 秒后，自动释放已保存截图的常驻全分辨率原图、清空 `URLCache` 并调用 `malloc_zone_pressure_relief` 主动归还空闲堆页。
- **PDF 解码缓存清理与去水印撤销栈封顶**：关闭工具箱或独立 PDF 插件窗口时主动清空 48 MB 解码缓存；图片去水印撤销历史封顶保留最近 8 步，避免连续处理高分辨率图片时内存无限增长；补齐录制/滚动边框与静默 OCR 浮窗的 `contentView` 清理。

### English

#### Memory Footprint & Runtime Efficiency Optimizations
- **Eliminated permanent `CFBundle` cache bloat & startup heap fragmentation**: Replaced per-app `Bundle(url:)` calls in Launcher and preference pane scanning with direct `Contents/Info.plist` reads inside per-item `autoreleasepool` blocks, single-pass `InfoPlist.loctable` parsing, a cached CamelCase regex, and deferred startup monitoring—cutting startup physical memory footprint by ~30% and halving heap fragmentation.
- **Smarter directory watching & idle file-index release**: `~/Downloads` and `~/Desktop` watchers now compare top-level `.app` signatures only so ordinary file saves never trigger full app rescans; Launcher's `localFiles` index automatically releases after 60s of idle time and refreshes on next open.
- **Automatic post-close memory trimming & idle screenshot release**: Closing managed windows, popovers, plugins, or capture flows schedules a debounced trim (2s) that releases committed full-resolution screenshots when no editor is open, clears `URLCache`, and returns idle heap pages via `malloc_zone_pressure_relief`.
- **PDF cache cleanup & bounded watermark undo stack**: Closing the Toolbox or standalone PDF plugin window clears the 48 MB `PDFImageCodec` cache; Image Watermark undo history is now capped at the last 8 frames to prevent unbounded RAM growth on 4K images; ensured border overlays and silent OCR toasts clear `contentView` on dismissal.

## [v0.4.2] - 2026-12-30

### 中文

#### 交互、搜索与视觉统一
- **启动台拼音首字母搜索全面增强**：解析系统应用 `InfoPlist.loctable` 中文本地化名称并纳入「访达」，支持多音字拼音（如 `wyyyy` → 网易云音乐）、驼峰/缩写首字母（如 `ws` → WebStorm、`td` → ToDesk、`uuyc` → UU远程）与纯汉字首字母，并将精确/前缀匹配应用置前展示。
- **全场景浮窗单击直达**：重构二维码结果浮窗及其他非激活浮窗（划词翻译、滚动长截图、录屏控制栏、菜单栏状态面板）的首击透传与滚动容器，单击链接或复制/操作按钮即可一次触发，无需先点击激活窗口。
- **全应用状态标识统一跟随主题强调色**：系统权限「已授权」、菜单栏与系统监测「温控正常」及风扇表盘、快捷键「无冲突」、翻译服务「使用中」、访达扩展状态、插件中心提示、身份生成器校验通过徽章及各类成功 Toast/状态条全面同步主题强调色（浅/深色自动适配）。

#### 样式与渲染性能优化
- **Markdown 实时预览与内置 Web 插件性能升级**：编辑器输入增加 85ms 防抖与 `requestAnimationFrame` 合帧，支持 `text-wrap: balance/pretty`、图片懒加载、`contain: layout style`、视口外 `content-visibility: auto` 及主题化细滚动条；世界时钟复用 `Intl.DateTimeFormat` 与卡片 DOM 并在页面隐藏时暂停计时；番茄专注钟进度条改为合成层 `scaleX`；便签草稿本持久化防抖 250ms 且正文输入不再重建侧栏列表；内置商店插件启动时自动同步最新页面并保留本地存储。

#### 稳定性、安全与缺陷修复
- **核心崩溃与安全加固**：修复中文金额大写遇到 `⑩`/`½` 等非 ASCII 数字越界崩溃与双符号解析错误；修复自动更新 `URLSession` 并发回调队列数据竞争与进度覆盖卡死问题；阻断远程 `plugin.json` 中 `file://` 本地文件读取路径并修复插件窗口关闭丢草稿与同级目录前缀校验问题。
- **截图、工具箱与系统监测修复**：修复框选忙碌态误点导致选区坍缩为 `8×8`、零位移拖动后画布失活、选区视图强引用泄漏、取色器与截图/录屏 Esc 热键冲突、取消重截后编辑器失焦与连续 Toast 淡出隐身问题；修复启动台 `xx`/`lower`/`title`/`swap`/`rmb` 触发词忽略目标样式及遮挡「身份·企业·地址生成器」问题；修复身份生成器误判 18 位纯数字前缀真实企业统一社会信用代码、女性顺序码偶现奇数、年龄未扣月日与东莞/港澳台区县重复 ID 问题；修复 Markdown 编辑态导出 PDF 白页竞态、带标题图片与含下划线链接解析错误；修复进程详情弹窗「终止/强制结束」无响应、多窗口/切色导致监测停刷、自动释放内存后台不生效、无谓 2s 后台蓝牙/Wi-Fi 轮询、`pmset` 阻塞主线程，以及访达彻底删除/乱码修复弹窗阻塞全局热键问题。

### English

#### Interaction, Search & Unified Accent Theming
- **Enhanced Launcher Pinyin Initials Search**: Reads macOS `InfoPlist.loctable` localized app names (including Finder), adds polyphonic Hanzi initials, CamelCase/acronym initials (e.g., `ws` → WebStorm, `td` → ToDesk), and promotes exact/prefix app matches.
- **Single-Click Floating Panels**: Rebuilt first-click delivery across the QR Code result panel (including multi-result scroll container) and non-activating floating panels (Selection Translation, Scroll Capture, Recording bar, Menu Bar Status Panel) so buttons and links fire immediately on the first click.
- **Unified Accent Color Across Status Badges & Indicators**: System permission "Authorized" indicators, "Normal Thermal" pills & fan gauge, shortcut "No Conflicts" badge, active translation provider "In Use" indicators, Finder extension status, Plugin Center banners, Identity Studio verification pills, and success Toasts/status bars now dynamically follow the selected preset or custom accent color.

#### Styling & Rendering Performance
- **Markdown Preview & Built-in Web Plugin Optimizations**: Added 85ms debouncing + `requestAnimationFrame` coalescing for live Markdown previews, `text-wrap: balance/pretty`, lazy image loading, CSS `contain` / below-the-fold `content-visibility: auto`, and themed thin scrollbars. World Clock now reuses `Intl.DateTimeFormat` and card DOM nodes while pausing when hidden; Focus Timer animates progress via compositor-only `scaleX`; Sticky Notes debounces persistence (250ms) and avoids sidebar rebuilds on body edits; installed store plugins auto-sync bundled updates while preserving `storage.json`.

#### Stability, Security & Bug Fixes
- **Crash, Concurrency & Security Fixes**: Fixed out-of-bounds crash in `toChineseRMB` on Unicode numeric symbols (`⑩`, `½`); serialized `AppUpdater`'s `URLSession` delegate queue (`maxConcurrentOperationCount = 1`) and guarded late progress callbacks from overwriting `.failed`/`.preparing`; blocked `file://` local file reads in remote `plugin.json` downloads, flushed pending plugin storage on window close, and hardened sibling-directory `file://` prefix checks.
- **Capture, Toolbox & System Monitor Fixes**: Fixed `ScreenRegionEditor` `8×8` collapse on busy clicks, disabled canvas after zero-delta drags, `SelectionView` retain cycle, Color Picker vs. Capture Esc hotkey conflicts, editor focus restoration after re-capture cancel, and overlapping Toast fade-out invisibility; fixed Launcher case-mode space triggers (`xx`/`lower`/`title`/`swap`/`rmb`) and plugin search shadowing; fixed `IdentityDataEngine` misclassifying all-numeric-prefix real USCCs as invalid Five-Star Cards, rare odd female sequence numbers, exact calendar age boundaries, duplicate district IDs, and validator edge cases; fixed Markdown PDF export race & inline image-title/underscore-URL parsing; fixed `ProcessDetailSheet` terminate alerts, System Monitor multi-window/accent-switch timer races, background auto-release memory, idle Bluetooth/Wi-Fi polling, main-thread `pmset` blocking, clipboard `.busy` clobbering, and non-modal Finder delete/garbled-name confirmations.

## [v0.4.1] - 2026-12-29

### 中文

#### 新功能
- **新增独立内置插件「身份·企业·地址生成器」**（与「快捷操作」随机数据完全独立，支持在启动台输入 `身份证` / `公司` / `地址` / `sfz` / `gs` / `dz` 独立窗口打开）：
  - 内置全国 31 个大陆省/直辖市/自治区及港澳台真实 **GB/T 2260 六位区划码、邮编与城市区号**，支持省 → 市 → 区/县三级联动。
  - **15 种多地区合规身份证**：涵盖中国大陆 18 位（`GB 11643-1999 MOD 11-2`）、香港 `HKID`（`MOD-11`）、澳门 `BIR`、台湾国民身份证（`MOI MOD-10`）、港澳台居民居住证（`810000` / `820000` / `830000`）、2023 版外国人永居五星卡，以及美国 `SSN`、新加坡 `NRIC/FIN`、日本 `My Number`、韩国 `RRN`、英国 `NINO`、德国 `Steuer-ID`（`ISO 7064 MOD 11,10`）、马来西亚 `MyKad`，严格按官方校验算法生成；支持直接键入年龄段、一键快捷年龄段及精确「指定生日」模式。
  - **公司企业与省市区地址**：按所选省市区生成公司全称、通过 `GB 32100-2015 MOD-31` 校验的 18 位统一社会信用代码、注册地址、带城市区号电话、Luhn 对公账号与收货地址，支持批量生成、单字段复制、JSON 导出及内置实时号码校验器。
- **新增「大小写转换」快捷操作（快捷操作面板 + 启动台）**：
  - 支持 **全大写（UPPER）**、**全小写（lower）**、**首字母大写（Title）**、**句首大写（Sentence）**、**大小写反转（sWAP）**，输入数字金额时自动附加 **中文财务金额大写**（如 `1234.56` → `壹仟贰佰叁拾肆元伍角陆分`）。
  - 启动台支持行内触发（如 `dx hello world`、`xx HELLO`、`金额大写 1234.56`）及模式标签（`case` / `dxx` / `大小写` + 空格，留空时自动预览当前剪贴板内容）。

#### 修复与体验优化
- **修复废纸篓为空报错与弹窗阻塞全局截图**：清空废纸篓前先检查项目数量，为空时直接以轻量悬浮 Toast 提示「废纸篓已经是空的」，不再触发 Finder `-10000` 报错；将关机/重启/退出登录/清空废纸篓及自动化权限弹窗升级为非模态浮窗，并将划词翻译无选区/超时、访达右键报错等改为非阻塞 Toast，彻底消除弹窗期间无法使用 `⌥A` 截图与快捷键的问题；同步优化深色模式、隐藏 Dock 与自动隐藏菜单栏的 System Events 权限提示。
- **修复二维码生成器配色圆点外圈偏移**：配色预设圆点改用同心 `ZStack` + `.strokeBorder` 渲染，消除偶数容器内奇数边距导致的亚像素偏移。

### English

#### New Features
- **New Standalone Native Plugin — Identity, Company & Address Studio** (separate from Quick Actions random data; launchable from Launcher via `identity` / `company` / `address` / `sfz` / `gs` / `dz`):
  - Built-in 3-level Province → City → District selector covering 31 Mainland provinces plus HK/MO/TW with authentic **GB/T 2260 6-digit codes, postal codes, and phone area codes**.
  - **15 Officially Validated Identity Formats**: Mainland China 18-digit (`GB 11643-1999 MOD 11-2`), Hong Kong `HKID` (`MOD-11`), Macau `BIR`, Taiwan National ID (`MOI MOD-10`), HK/MO/TW Residence Permits (`810000`/`820000`/`830000`), China Foreign Permanent Resident Card (2023 Five-Star Card), US `SSN`, Singapore `NRIC/FIN`, Japan `My Number`, Korea `RRN`, UK `NINO`, Germany `Steuer-ID` (`ISO 7064 MOD 11,10`), and Malaysia `MyKad`, with editable age ranges, one-click age presets, and exact birth date mode.
  - **Region-Linked Company & Address Generator**: Generates company names, `GB 32100-2015 MOD-31` verified 18-character USCC tax codes, registered addresses, area-coded phones, Luhn bank accounts, and shipping addresses with batch export (plain text & JSON) plus a built-in live ID/USCC validator.
- **New Case Converter Quick Action (Quick Actions Panel & Launcher)**:
  - Converts text to **UPPERCASE**, **lowercase**, **Title Case**, **Sentence case**, and **Swap Case**, plus automatic **Chinese financial RMB uppercase** for numeric amounts (e.g. `1234.56` → `壹仟贰佰叁拾肆元伍角陆分`).
  - Works inline in Launcher (`dx ...`, `xx ...`, `case ...`) or as a space-triggered mode tag (`case ` — automatically previews the current clipboard when left empty).

#### Fixes & Polish
- **Empty Trash preflight & non-blocking system dialogs**: Checks Trash item count before prompting—when empty, displays a non-blocking Toast (`Trash is already empty`) instead of triggering Finder's `-10000` error. Converted destructive system confirmations and automation permission prompts to non-modal floating panels and moved selection-translation/Finder status notices to non-blocking Toasts so global hotkeys (`⌥A` screenshots) never freeze while prompts are open. Improved System Events automation error reporting for Dark Mode, Dock auto-hide, and menu bar auto-hide toggles.
- **QR Code color swatch ring alignment**: Replaced negative-padded stroke with concentric `ZStack` + `.strokeBorder` to eliminate subpixel offset on active color presets.

## [v0.4.0] - 2026-12-28

### 中文

#### 品牌焕新：正式更名为 Trove 并启用全新模块化图标
- **全新品牌与视觉识别**：应用正式升级为 **Trove**，全量采用纯原生 CoreGraphics 绘制的 **晴空蓝渐变底 + 黄金比例四格超椭圆 Bento + 暖金星芒** 图标，同步更新应用图标（`AppIcon.icns`）、菜单栏状态面板图标、关于面板与带星芒镂空的 `16pt` 菜单栏单色模板图标。
- **零感知平滑升级与数据兼容**：保留既有 macOS Bundle Identifier（`dev.nookbox.screenshot`）与签名标识，升级后屏幕录制、辅助功能、蓝牙等系统权限与偏好设置无缝保留；首次启动自动将 `~/Library/Application Support/NookBox`（或旧版 `Shiguang`）迁移至 `Trove`，完整兼容旧版剪贴板媒体、AI 加密密钥与历史配置备份。
- **全场景文案与仓库信息同步**：同步更新应用主窗口、弹窗、快捷键提示、4 国语言本地化（简体中文 / English / 日本語 / 한국어）、访达扩展显示名（`Trove Finder`）、内置插件署名、默认导出文件名、内置自更新仓库地址与中英文 README。

### English

#### Brand Refresh: Renamed to Trove with a New Modular Icon
- **New Brand & Iconography**: Rebranded from NookBox to **Trove**, featuring a pure CoreGraphics **cerulean-to-cobalt gradient + golden-ratio 4-tile continuous superellipse Bento + sunlit amber spark** icon across `AppIcon.icns`, the Menu Bar Status Panel, About panel, and a matching `16pt` monochrome menu bar template icon with a precision 4-point spark cutout.
- **Seamless Migration & Full Compatibility**: Preserved the macOS Bundle Identifier (`dev.nookbox.screenshot`) and signing identity so existing Screen Recording, Accessibility, Bluetooth, and other permissions plus `UserDefaults` carry over without re-authorization. On first launch, `~/Library/Application Support/NookBox` (or legacy `Shiguang`) migrates automatically to `Trove`, keeping clipboard media, encrypted AI keys, and configuration backups fully compatible.
- **Unified Naming Across App, Localizations & Repository**: Updated all window titles, menus, alerts, 4-language localizations (`zh-Hans`, `en`, `ja`, `ko`), Finder extension display name (`Trove Finder`), built-in plugin authorship, default export filenames, self-updater GitHub repository URL (`youcanyoudonocannobb/Trove`), and bilingual READMEs.

## [v0.3.8] - 2026-12-28

### 中文

#### Web 界面现代标准化与安全优化（Markdown 预览 & 8 款内置 Web 插件）
- **深色模式与强调色全链路适配**：为 Markdown 实时预览及全部 8 款内置 Web 插件补齐 `<meta name="color-scheme" content="light dark">`、`:root` 浅/深色 `color-scheme`、`accent-color` 与 `color-mix()` 动态派生强调色及 `::selection` 选区高亮，使原生滚动条、下拉框与滑块自动跟随外观与自定义强调色，消除深色模式初加载闪白。
- **独立插件窗口容器响应式升级**：在公共插件布局中引入 `@container plugin` 容器查询，自由拉窄独立插件窗口时，双栏卡片、Cron 5 列输入、便签分栏和世界时钟卡片自动单列堆叠；便签列表改为弹性撑满窗口高度，`<textarea>` 限制仅纵向拖拽缩放；Markdown 预览表格新增可横向滚动的外层 `.table-wrapper` 与吸顶 `<th scope="col">` 表头。
- **键盘可达性、焦点反馈与语义增强**：补齐 `<html lang>`、`<title>`、`<main>` 地标、`<label for>` 绑定、`aria-live` 状态播报、`:focus-visible` 焦点环、按压微缩放反馈及 `prefers-reduced-motion` 支持；将便签列表项与世界时钟城市卡片升级为原生 `<button type="button">`；番茄钟数字改用流式 `clamp()` 排版并补充 `progressbar` 语义。
- **DOM 净化与防 XSS 加固**：JWT 解析器改为纯 DOM `textContent` 构建徽章，消除 `innerHTML` 注入风险；SVG Studio 升级为 `DOMParser` 解析 + 节点/属性白名单清洗（拦截 `<foreignObject>`、`javascript:` URL 及无引号事件属性）；Markdown 代码块复制改用事件委托，导出 HTML 的 `<title>` 增加实体转义。

### English

#### Modern Web UI, Accessibility & Security Upgrades (Markdown Preview & 8 Built-in Web Plugins)
- **Full Dark Mode & Accent Color Integration**: Added `<meta name="color-scheme" content="light dark">`, root light/dark `color-scheme`, `accent-color`, `color-mix()` dynamic accent tints, and `::selection` styling across Markdown live preview and all 8 built-in Web plugins so native scrollbars, dropdowns, and range sliders follow system/app themes and custom accent colors without initial white flashes.
- **Container-Query Responsive Plugin Layouts**: Added `@container plugin` queries so dual-column cards, 5-field Cron inputs, Sticky Notes split panes, and World Clock grids automatically stack cleanly in narrow standalone plugin windows; made the Sticky Notes list flex-fill window height, constrained `<textarea>` to `resize: vertical`, and wrapped Markdown tables in a keyboard-scrollable `.table-wrapper` with sticky `<th scope="col">` headers.
- **Keyboard Accessibility, Focus & Semantics**: Added `<html lang>`, `<title>`, `<main>` landmarks, explicit `<label for>` bindings, `aria-live` status regions, `:focus-visible` outlines, subtle active press feedback, and `prefers-reduced-motion` handling; upgraded Sticky Notes items and World Clock city cards to native `<button type="button">` elements; updated Focus Timer typography with fluid `clamp()` sizing and `progressbar` semantics.
- **DOM Sanitization & XSS Hardening**: Rebuilt JWT Inspector status badges with safe DOM `textContent` nodes instead of `innerHTML`; upgraded SVG Studio to `DOMParser` + allowlist node/attribute sanitization (blocking `<foreignObject>`, `javascript:` URLs, and unquoted event handlers); switched Markdown code-copy buttons to delegated events and HTML-escaped exported `<title>` tags.

## [v0.3.7] - 2026-12-28

### 中文

#### 新功能与体验增强
- **状态面板新增「活动监视器」快捷入口**：在菜单栏系统状态面板的设备控制行（Wi-Fi / 蓝牙 / 输入法右侧）新增「活动监视器」卡片，与下方 4 列快捷控制网格完美对齐，点击即可快速打开 macOS 系统活动监视器；同步补全 4 种界面语言文案与自适应文字缩放。
- **图片去水印「一键改用遮挡修补重试」**：当「智能无损」模式在涂抹/框选区域未识别到半透明水印时，保留涂抹选区并在底部状态栏提供一键切换「遮挡修补」重试按钮。

#### 内存占用与泄漏深度优化
- **彻底修复 IOKit 温度传感器 CoreFoundation 泄漏**：将动态调用的 `IOHIDEventSystemClientCreate`、`IOHIDEventSystemClientCopyServices`、`IOHIDServiceClientCopyProperty`、`IOHIDServiceClientCopyEvent` 返回类型修正为 `Unmanaged` 并通过 `.takeRetainedValue()` 正确平衡引用计数，消除长时间后台运行累计泄漏数万个 `HIDEvent` / `NSArray` / `CFString` 的问题。
- **关闭窗口与面板时释放隐藏 SwiftUI 视图树与 `WKWebView`**：
  - 设置窗口改为按需挂载 `SettingsView` 并在关闭/隐藏后释放视图树（保留窗口壳与记忆位置）；菜单栏状态面板、工具箱、剪贴板、快捷操作、快速编辑、选区覆盖层、Toast 提示与桌面整理看板关闭时立即释放视图与底层 `IOSurface`。
  - `WKWebView`（Markdown 预览与 Web 插件）在 `dismantleNSView` 中主动停止加载、移除脚本与消息处理器并清空页面，避免关闭后 WebKit 辅助进程长期常驻。
  - Dock 窗口预览隐藏时立即释放 ScreenCaptureKit 缩略图并在闲置 15 秒后回收面板。
- **清理事件监听与有界化缓存、按需加载 OCR 模型**：
  - 标注画布移出窗口时注销 `popoverKeyMonitor`，选区覆盖层销毁时清理 `spaceReleaseMonitor` 与 Combine 订阅。
  - 剪贴板缩略图缓存上限设为 60 项并在关闭窗口时清空，`PDFImageCodec.cache` 增设 24 项 / 48 MB 上限。
  - 移除启动后 2 秒预热 Vision OCR 神经网络模型（改为首次 OCR 时按需加载），启动常驻内存直降约 55 MB；实测 `leaks` 零泄漏。

#### 图片去水印算法升级（显著减少残留）
- **智能无损（`smartAlpha`）**：
  - 在 `restoreConstantAlphaWatermark` 中新增平坦背景微残留对齐与 1px 外圈抗锯齿光晕清扫，消除文字边缘淡灰轮廓与 JPEG 振铃。
  - 收紧单层水印单背景启发式门槛，修复渐变/照片/投影水印被误拦截导致仅清除 ~5% 的问题。
  - `removeSingleSemiTransparentWatermark` 新增 RGB 色彩距离投票（识别中灰底彩色水印）、2px 外缘清扫，以及基于黑/白射线投影的 4px 双极性投影/发光清理与双重干净中值重建（阴影白字水印清除率由 5.1% 提升至 99.9%）。
- **遮挡修补（`inpaint`）**：
  - 从单纯模糊扩散升级为「自适应 2px 光晕吸收 + 多网格调和基底 + 由外向内洋葱皮 PatchMatch 纹理合成与加权投票」，在纹理/条纹/照片背景上实现自然无缝重建。

### English

#### New Features & UX Improvements
- **Activity Monitor quick entry in System Status Panel**: Added an **Activity Monitor** quick chip (`waveform.path.ecg`) next to Wi-Fi, Bluetooth, and Input Source in the Menu Bar Status Panel (forming a crisp 4-column grid matching the rows below) to launch macOS Activity Monitor in one click, with 4-language localization and adaptive label scaling.
- **One-click Inpaint retry in Image Watermark**: When **Smart Lossless** finds no semi-transparent watermark inside brushed/boxed shapes, the mask is preserved and the status bar offers a one-click **Retry with Inpaint** button.

#### Memory Usage & Leak Optimizations
- **Fixed CoreFoundation Create/Copy-rule leaks in IOKit thermal polling**: Updated dynamic `IOHIDEventSystemClientCreate`, `IOHIDEventSystemClientCopyServices`, `IOHIDServiceClientCopyProperty`, and `IOHIDServiceClientCopyEvent` bindings to return `Unmanaged` and balance ownership via `.takeRetainedValue()`, eliminating tens of thousands of leaked `HIDEvent` / `NSArray` / `CFString` objects during long-running sessions.
- **Teardown hidden SwiftUI view trees & `WKWebView` instances on close**:
  - Settings now mounts `SettingsView` lazily and releases its `contentViewController` when hidden/closed (preserving autosaved window frame); Status Panel, Toolbox, Clipboard, Quick Actions, Quick Editor, Screen Region Overlay, Toasts, and Desktop Organizer board release their hosting views and backing `IOSurface` buffers on dismiss.
  - `WKWebView` (Markdown Preview & Web Plugins) explicitly stops loading, removes user scripts/handlers, and clears content in `dismantleNSView` so WebKit XPC helper processes exit instead of lingering indefinitely.
  - Dock Preview clears ScreenCaptureKit thumbnails immediately on dismiss and tears down the hidden panel after 15 seconds of inactivity.
- **Event monitor cleanup, bounded image caches & on-demand OCR loading**:
  - Unregister `NativeImageCanvas.popoverKeyMonitor` when no canvas is attached and clean up `ScreenRegionEditorView` monitors/subscriptions on teardown.
  - Cap clipboard thumbnail cache at 60 items (cleared on close) and bound `PDFImageCodec.cache` to 24 items / 48 MB.
  - Removed eager launch-time Vision OCR neural model prewarming (~55 MB lower startup footprint; OCR models now load on demand). Verified `0 leaks` under macOS `leaks`.

#### Image Watermark Removal Quality Upgrade
- **Smart Lossless (`smartAlpha`)**:
  - Added flat-background micro-residue snapping and a 1px outer anti-aliasing halo sweep in `restoreConstantAlphaWatermark` to eliminate faint glyph contours and JPEG ringing.
  - Tightened the single-backdrop heuristic in `removeSingleLayerWatermark` so gradients, photos, and drop-shadow watermarks are no longer misclassified with partial erasure.
  - Enhanced `removeSingleSemiTransparentWatermark` with RGB color-distance voting for mid-tone colored watermarks, a 2px outer fringe sweep, and ray-projected 4px dual-polarity shadow/glow cleanup with clean-median reconstruction (lifting shadowed white watermark cleanup from 5.1% to 99.9%).
- **Opaque Inpaint (`inpaint`)**:
  - Replaced blurry harmonic-only fill with an adaptive 2px halo guard, coarse-to-fine multi-grid harmonic base, and boundary-inward onion-peel **PatchMatch exemplar texture synthesis** with weighted patch voting for crisp, natural texture reconstruction.

## [v0.3.6] - 2026-12-25

### 中文

#### 新功能
- **快捷系统控制全面扩展（菜单栏状态面板 & 系统监测概览）**：
  - 新增原生 **音量控制**（`CoreAudio` 实时 0–100% 滑块、一键静音、音频输出设备切换）、**Wi-Fi**（`CoreWLAN` 状态与一键开关、复制局域网 IP）、**蓝牙**（`IOBluetooth` 开关、重启蓝牙、已配对设备一键连接/断开与权限校验）、**输入法**（Carbon `TextInputSources` 实时显示与一键切换），以及系统监测概览中的 **电池/电源状态行**。
  - 菜单栏状态面板中，声音独立成行，Wi-Fi / 蓝牙 / 输入法采用与下方快捷控制完全一致的等宽卡片样式与原生 `NSMenu` 弹出菜单，同时完整保留原有合盖不休眠、隐藏菜单栏、深浅色、隐藏桌面、隐藏 Dock、锁屏、屏保与清空废纸篓等全部快捷控制。
- **访达右键增强新增 10+ 项实用操作**：
  - **剪切 & 粘贴已剪切项目**：右键剪切文件/文件夹后，在任意目标文件夹空白处右键一键移动粘贴并自动清空剪切状态。
  - **发送快捷方式到桌面**：为选中项目在桌面创建原生 macOS 替身（自动重名编号）。
  - **隔空投送（AirDrop）**：一键调起系统原生 AirDrop 分享。
  - **使用文件名新建文件夹**：按首个选中文件去后缀名称新建目录并将选中项自动移入。
  - **文件信息面板**：查看路径、大小/项数、POSIX 权限、创建/修改时间，以及 **MD5 / SHA-256** 校验和一键复制。
  - **文件（夹）图标**：内置 7 色渐变文件夹图标、从图片自定义图标与恢复默认图标。
  - **文件属性与修复**：授予读写权限（递归解除只读与 `uchg` 锁定）、单文件隐藏/取消隐藏、批量切换文件扩展名显示/隐藏、智能识别并预览修复 GB18030/GBK/UTF-8/Shift-JIS/Big5 乱码文件名。

#### 修复与优化
- **修复软件待更新小红点提示消失**：
  - 新增 `badgedStatusImage`，无论是否开启菜单栏图标折叠，均将带白边描边的待更新红点直接绘制到菜单栏 `NSImage` 中，彻底避免 macOS 27 `MenuBarAgent` 丢弃/裁切子视图；并在检测到新版本及切换外观时立即重绘菜单栏图标。
  - 同步在菜单栏状态面板顶部新增「发现新版本 · 立即更新」红点横条，并在设置窗口顶栏「通用」标签显示待更新红点提示。
- 补齐 `Info.plist` 蓝牙权限说明（`NSBluetoothAlwaysUsageDescription`）及全部新增英文文案，新增访达扩展右键与快捷控制单元测试。

### English

#### New Features
- **Expanded Quick System Controls (Menu Bar Status Panel & System Monitor Overview)**:
  - Added native **Volume** control (`CoreAudio` zero-latency 0–100% slider, mute toggle, and audio output device switcher), **Wi-Fi** (`CoreWLAN` power toggle & LAN IP copy), **Bluetooth** (`IOBluetooth` power toggle, Bluetooth restart, paired device connect/disconnect), **Input Source** switcher (Carbon `TextInputSources`), and **Battery / Power** row in System Monitor Overview.
  - Styled the Menu Bar Status Panel with a dedicated volume slider row and uniform Wi-Fi / Bluetooth / Input Source cards powered by native `NSMenu` popups matching the existing quick action grid, preserving all existing quick controls.
- **10+ New Finder Context Menu Actions**:
  - **Cut & Paste Cut Items** (cross-folder move via Finder right-click), **Send Alias to Desktop**, **AirDrop**, **New Folder from Name** (creates stem folder and moves selection inside), **File Info** inspector (path, size, POSIX permissions, timestamps, one-click **MD5 / SHA-256** checksum copy), **File / Folder Icons** (7 colored presets, custom image picker, restore default), and **Attributes & Repair** (Grant Write Permission & clear `uchg`, Hide / Unhide Selected Items, Toggle File Extension visibility, and smart Garbled Filename repair with preview confirmation).

#### Fixes & Improvements
- **Restored pending software update red dot badge**:
  - Added `badgedStatusImage` to draw the white-rimmed red update dot directly into the menu bar `NSImage` in both paired and unpaired modes (preventing macOS 27 `MenuBarAgent` from dropping/clipping subviews) and triggered immediate status-item redraws on update availability and appearance changes.
  - Added an in-panel red-dot update banner to the Menu Bar Status Panel and a red dot indicator on the Settings **General** tab when a newer release is available.
- Added `NSBluetoothAlwaysUsageDescription` to `Info.plist`, completed English localization for all new UI/menu strings, and added unit tests covering the new Finder actions and system controls.

## [v0.3.5] - 2026-12-25

### 中文

#### 新功能
- **统一双运行时插件体系与插件中心**：
  - 全新 **插件中心** 支持「内置原生插件 + Web 扩展插件」统一管理，顶部标题、操作按钮、搜索栏与分类筛选条固定悬浮，仅下方插件卡片列表滚动。
  - **15 款内置原生插件** 纳入统一管理（工具箱 7 大工具：JSON 与文本比对、Markdown 编辑器、编解码转换、二维码生成器、PDF 转换与编辑、图片水印与去水印、代码语言转换；以及剪贴板历史、快捷操作模板、文字翻译、屏幕取色器、系统监测与进程管理、程序坞窗口预览、菜单栏图标收纳、桌面整理与浮板），支持按需启停、后台服务与顶部导航实时联动，并可各自在独立窗口中并行打开与单独置顶。
  - **Web 扩展插件商店与自定义插件**：内置 8 款离线插件（正则实验室、Cron 表达式解析器、JWT 令牌解析器、番茄专注钟、便签草稿本、单位与进制换算、SVG 预览与优化、世界时钟与时区），支持中英文/拼音搜索、本地导入（`.nookplugin` / `.zip` / 文件夹 / 单 `.html`）、在线链接下载安装、导出分享与新建示例插件，每个插件以独立窗口运行并提供 `window.nookbox` 剪贴板/存储/主题同步桥接。
  - **启动台全面融合**：所有已启用的原生插件与已安装的 Web 插件均可直接在启动台通过名称、关键词或拼音搜索并独立窗口打开，停用后自动从启动台隐藏。
- **工具箱新增 Markdown 查看与编辑器**：
  - 支持分栏 / 编辑 / 预览三种视图、格式工具栏、自动提取的大纲目录、文件拖拽与打开/保存（`⌘S`）/另存为，以及导出 HTML 与 PDF，同时可作为独立原生插件窗口单开或通过启动台 `md` / `markdown` 直达。
- **系统监测内存页新增进程管理**：
  - 默认展开且支持折叠，提供实时搜索、按内存 / CPU / PID / 名称升降序排序、点击表头切换排序、进程详情弹窗、一键复制 PID、优雅终止（`SIGTERM`）与强制结束（`SIGKILL`），并自动保护系统核心与 NookBox 自身进程。

#### 体验优化与修复
- **横向滚动鼠标滚轮免 Shift 优化**：新增 `HorizontalWheelScrollView`，覆盖设置顶栏、插件中心分类条、工具箱标签栏、剪贴板筛选栏、Markdown 工具栏、语言转换预设、桌面整理工作区与 Dock 窗口预览条，普通单向滚轮鼠标可直接横向滚动，同时完整保留 `Shift + 滚轮`、触控板双指横滑与系统自然滚动方向。
- **剪贴板置顶操作优化**：分离行点击与置顶/复制按钮手势、悬停操作按钮自动收起悬浮预览避免遮挡、缓存预览内容减少闪烁、新增置顶左侧强调条与 `⌘P` 快捷键支持，并支持仅清理未置顶记录。
- **稳定性、性能与本地化修复**：修复自定义强调色 `ColorPicker` 弹窗销毁、启动台隐藏后键盘监听释放、截图编辑窗口切换语言刷新、快捷操作随机值抖动与复制反馈、应用展示名跟随语言、长截图弹窗激活与本地化、`AppLocalization` 资源包缓存、剪贴板每日清理节流，以及独立测试脚本与英文文案补全。

### English

#### New Features
- **Unified Dual-Runtime Plugin System & Plugin Center**:
  - Added the **Plugin Center** combining **Built-in Native Plugins** and **Web Extension Plugins**, with a sticky non-scrolling header (title, import/download actions, search bar, and filter chips) above the scrollable plugin grid.
  - Registered **15 built-in native plugins** (all 7 Toolbox tools — JSON & Diff Studio, Markdown Studio, Codec Converter, QR Code Studio, PDF Studio, Image Watermark, Code Converter — plus Clipboard History, Quick Actions, Text Translation, Screen Color Picker, System Monitor, Dock Window Preview, Menu Bar Collapse, and Desktop Organizer) with live on/off toggles synced to background services and navigation, plus independent pinnable windows for concurrent multi-window use.
  - Added **8 offline built-in Web plugins** (Regex Lab, Cron Studio, JWT Inspector, Focus Timer, Sticky Notes, Unit & Base Converter, SVG Studio, World Clock) with Chinese/English/Pinyin search, local import (`.nookplugin` / `.zip` / folder / standalone `.html`), remote URL download & install, export, starter template generator, and independent `WKWebView` windows with the `window.nookbox` clipboard/storage/theme bridge.
  - **Launcher integration**: All enabled native plugins and installed Web extensions are searchable in Launcher by name, keyword, or Pinyin and open directly in independent windows; disabled native plugins automatically disappear from Launcher.
- **Markdown Editor & Viewer in Toolbox**:
  - Split / Edit / Preview modes, formatting toolbar, auto-generated outline TOC, file open/drag-drop/save (`⌘S`)/Save As, and HTML/PDF export, launchable as a standalone native plugin window or via `md` / `markdown` in Launcher.
- **Process Manager in System Monitor (Memory tab)**:
  - Collapsible (expanded by default) process list with live search, sorting by Memory / CPU / PID / Name (ascending/descending with clickable headers), process detail sheet, one-click Copy PID, graceful Terminate (`SIGTERM`), and Force Quit (`SIGKILL`) with system/self protection.

#### Improvements & Fixes
- **Direct mouse-wheel horizontal scrolling (no Shift needed)**: Added `HorizontalWheelScrollView` across horizontal strips (Settings narrow header, Plugin Center filter chips, Toolbox tab bar, Clipboard filter bars, Markdown toolbar, Code Converter presets, Desktop Organizer workspaces, and Dock window preview) so standard mouse wheels scroll horizontally directly while preserving `Shift + wheel`, horizontal trackpad swipes, and Natural Scrolling direction.
- **Improved clipboard pinning ergonomics**: Separated row tap gestures from pin/copy button clicks, auto-dismissed hover previews over action buttons, cached preview payloads, added pinned accent indicators and `⌘P` support, and allowed clearing unpinned entries only.
- **Stability, performance & localization fixes**: Fixed custom accent `ColorPicker` popover lifecycle, Launcher key-monitor cleanup on hide, capture editor locale refresh, Quick Actions random-value flicker and copy feedback, localized app display names, scroll-capture alert activation/i18n, `AppLocalization` bundle caching, daily clipboard pruning throttling, standalone test scripts, and complete English localization.

## [v0.3.4] - 2026-12-25

### 中文

#### 修复与优化
- **整窗吸附截图去除四角黑色残余**：
  - 单击吸附截取单个窗口时，改用 `ScreenCaptureKit` 的 `SCContentFilter(desktopIndependentWindow:)` 独立抓取目标窗口（开启 `ignoreShadowsSingleWindow`、`ignoreGlobalClipSingleWindow`、`shouldBeOpaque = false` 与透明背景），输出干净的透明圆角画面，不再连带截入窗口圆角后方的暗色桌面与投影残余。
  - 保留悬停候选窗口的 `windowID` 与原始边界，自动支持部分超出屏幕边缘的窗口裁剪；若目标为临时菜单或抓取超时（1.5 秒）则平滑回退到冻结画面裁剪，手动拖拽框选与 `Tab` 局部元素吸附保持不变。
  - 移除画布绘制图片前的不透明白色矩形底衬，改为直接对图像本体应用投影，透明圆角在原位选区编辑与历史预览中显示更自然。
- **修复菜单栏状态面板在 1x 非 Retina 屏下的圆角突出**：
  - 新增 `RoundedVisualEffectView`，移除按 `2x` 硬编码的 9 宫格 `capInsets` 拉伸蒙版，改为根据窗口实际尺寸与当前显示器 `backingScaleFactor` 1:1 动态生成与 SwiftUI 完全一致的 `12pt` 连续圆角蒙版，解决 1x 屏下毛玻璃圆角被放大至 `24pt`、白色背景下细边框外凸露白的问题。
  - 为状态面板内容补充 `maxHeight: .infinity` 顶部对齐，消除高度向上取整后的细微边缘偏移。

### English

#### Fixes & Improvements
- **Eliminated dark corner residue on single-click window captures**:
  - Single-click whole-window captures now isolate the target window via `ScreenCaptureKit`'s `SCContentFilter(desktopIndependentWindow:)` (`ignoreShadowsSingleWindow`, `ignoreGlobalClipSingleWindow`, `shouldBeOpaque = false`, clear background), producing crisp transparent rounded corners without dark desktop wallpaper or shadow triangles behind the corners.
  - Preserved candidate `windowID` and full window bounds to cleanly crop partially off-screen windows, with a 1.5s watchdog fallback to the frozen display crop for transient menus; manual drag selection and `Tab` sub-element snapping remain unchanged.
  - Removed the opaque white rectangle backdrop behind images in `ImageCanvas.draw(_:)` so shadows follow the image's alpha silhouette and transparent window corners render cleanly in both in-place editing and history previews.
- **Fixed menu bar status panel corner protrusion on 1x displays**:
  - Replaced the hardcoded 2x 9-slice `capInsets` mask with `RoundedVisualEffectView`, regenerating an exact-size `12pt` continuous rounded mask matching SwiftUI's path for the current window bounds and `backingScaleFactor`, fixing the doubled `24pt` backdrop mask that left the `12pt` border protruding on white backgrounds on 1x monitors.
  - Added `.frame(maxHeight: .infinity, alignment: .top)` to `SystemStatusPopoverView` so border strokes stay flush with the rounded panel height.

## [v0.3.3] - 2026-12-24

### 中文

#### 修复与优化
- **截图选区稳定性修复**：
  - 选区出现前的屏幕冻结增加 2.5 秒 watchdog；ScreenCaptureKit 偶发无响应时自动降级为实时选区，不再出现“按了截图没反应、再次按也被忽略”的卡死。
  - 选区完成后的截图超时由 20 秒缩短为 10 秒，超时时同时取消预取任务，并在异步返回点检查取消状态，避免超时后重复完成。
  - 为选区冻结与截图超时增加 `capture` 分类日志，便于后续定位。
- **菜单栏状态面板圆角收紧**：面板圆角由 22pt 调整为更紧凑的 12pt 连续圆角，并重新截取中英文状态面板截图。
- **英文界面补全**：补齐系统监测、状态面板、风扇控制、设置页与强调色名称等约 220 条缺失英文文案；运行时长、macOS 版本/Build、剪贴板日期与图片摘要改为跟随应用语言；状态面板 IP 不再换行，英文磁贴标签更紧凑。
- **介绍页同步**：重写中英文 README，新增系统状态面板、系统监测、风扇控制、剪贴板置顶、强调色与监测演示等中英文截图/动图，并同步更新仓库简介与 topics。

### English

#### Fixes & Improvements
- **Region selection reliability**:
  - Added a 2.5-second watchdog around the pre-overlay display freeze; if ScreenCaptureKit stalls, selection falls back to a live overlay instead of leaving the screenshot action stuck and ignoring further hotkey presses.
  - Reduced the post-selection capture timeout from 20s to 10s, cancelled snapshot prefetch on timeout, and added cancellation checks after async returns so late results cannot complete twice.
  - Added `capture` category logs for selection freeze and capture timeouts.
- **Tighter status panel corners**: Reduced the menu bar status panel corner radius from 22pt to compact 12pt continuous corners and refreshed the English and Chinese screenshots.
- **Completed English localization**: Added ~220 missing English strings for System Monitor, status panel, fan control, Settings, and accent names; uptime, macOS version/build, clipboard dates, and image summaries now follow the in-app language; the status panel IP stays on one line and English tile labels are more compact.
- **Landing page sync**: Rewrote README and README.zh-CN, added refreshed English/Chinese screenshots and GIFs for the status panel, System Monitor, fan control, pinned clipboard, accent colors, and monitor demos, and updated the repository description and topics.

## [v0.3.2] - 2026-12-24

### 中文

#### 新功能与体验优化
- **强调色扩展为 7 预设 + 自定义调色板与 Hex 输入**：
  - `AppAccentColor` 新增 7 个预设色（`海蓝 / 青绿 / 翠绿 / 琥珀 / 珊瑚 / 玫红 / 靛紫`）与 `custom` 自定义入口，点击彩虹圆点弹出原生 `ColorPicker` + Hex 输入校验 + 实时预览，持久化保存并实时同步到主窗口、菜单栏弹窗与截图框选边框。
- **剪贴板面板与主窗口全面优化**：
  - 新增 **「置顶」筛选标签** 与实时计数（独立面板与主窗口同步支持）。
  - 扩大置顶按钮点击热区至 `30×30`，为主窗口剪贴板视图补齐置顶按钮与右键菜单（复制 / 置顶 / 取消置顶 / 删除）。
  - 复制后立即同步 `orderOut` 并先收起悬浮预览，消除双击关闭卡顿。
  - 修复双击剪贴板内容后未自动粘贴到光标处的问题：移除在 Chrome / VS Code / Electron / 终端等应用中易误拒的 `hasTextInsertionPoint` 阻断检查（保留辅助功能权限与 `!IsSecureEventInputEnabled()` 安全保护），并将激活后等待缩短至 `80ms`。
- **菜单栏状态弹窗圆角、截图与关闭逻辑重做**：
  - 圆角统一升级为更柔和的 `22pt` Apple 连续圆角（`.continuous`），使用 `CALayer` 渲染的 9 宫格 `NSVisualEffectView.maskImage` 同步裁切毛玻璃与窗口阴影，设置透明底层与 `.none` 动画，显示前先完成布局与 `invalidateShadow()`，彻底消除弹出瞬间方形轮廓闪烁及底部圆角白边。
  - 支持直接截取菜单栏状态弹窗及悬停自动框选（将 `statusPanel` 纳入 `visibleOwnCapturableWindows()`，放行 `ownSystemChromeWindowIDs()` 与 `shouldIncludeWindowCandidate` 中的自身可截图悬浮窗）。
  - 打开完整应用或切换任意自身窗口时自动关闭弹窗（`presentManagedWindow` 调用 `closeStatusPanel()`，本地监听扩展至鼠标点击并监听 `NSWindow.didBecomeKeyNotification`，忽略自身菜单栏图标、下拉菜单与截图选区窗）。
  - 点击「打开完整应用」默认回到第一个 Tab（「通用」）。
- **设置页与视觉对比度优化**：
  - 通用设置中将菜单栏图标收缩相关 3 项拆分为独立的 **「菜单栏图标收起」** 子模块。
  - 「温控正常 / 偏高 / 较高」徽章改为明暗动态高对比度配色（浅色 `#0A6B4A`，深色 `#4BE3A8`），增强胶囊底色与描边，深浅背景均清晰可读；弹窗内成功横幅、IP 已复制与可回收提示同步采用。
  - 全局 `.pickerStyle(.menu)` 下拉框改为 `.tint(Palette.accent)` 跟随强调色并保持 `.foregroundStyle(Palette.ink)`（暗黑模式白字）。
  - 框选颜色动态跟随强调色；按 `Tab` 切换局部/窗口框选时显示居中模式提示条（并修复 `promptLayer` 坐标系偏移），无辅助功能权限时给出清晰提示。
  - 框选工具栏描述文字改为深炭灰底胶囊 + 白色文字 + 细亮描边，在深色截图背景下清晰可读。
  - 导入/粘贴图片操作栏与框选操作栏 UI 保持一致，且不再自动打开主窗口（`2fb63b1`）。

#### 清理
- 移除 `SystemStatusPopoverView` 中误留的 2 处重复 `isLowPowerMode` 图标块，合并 `SystemStatusPopoverView` 与 `SystemToolkitView` 中重复的 `thermalTint` 定义，并清理 `SelectedTextReader.swift` 中不再使用的 `hasTextInsertionPoint` 及其私有辅助代码（净删 117 行）。

---

### English

#### New Features & Improvements
- **Expanded Accent Color to 7 presets + custom color wheel & Hex input**:
  - `AppAccentColor` now includes 7 presets (`Blue / Teal / Emerald / Amber / Coral / Rose / Purple`) plus a custom rainbow swatch popover with native `ColorPicker`, Hex validation, live preview, and persistence applied across the main window, status panel, and selection frame.
- **Clipboard panel & window improvements**:
  - Added a **Pinned** filter tab with live count in both the standalone clipboard panel and the main window view.
  - Enlarged pin button hit areas to `30×30` and added pin buttons plus context menus (`Copy / Pin / Unpin / Delete`) to the main window clipboard view.
  - Dismissed hover previews before copying and ordered out `clipboardWindow` synchronously for snappy close on double-click / Enter.
  - Fixed double-click failing to auto-paste at the caret in Chrome, VS Code, Electron, and terminal apps by removing the overly strict `hasTextInsertionPoint` gate (keeping Accessibility trust and `!IsSecureEventInputEnabled()` guards) and tightening post-activation delay to `80ms`.
- **Menu bar status panel corners, captureability & dismissal fixes**:
  - Upgraded panel corners to a softer `22pt` continuous squircle (`.continuous`) backed by a 9-slice `NSVisualEffectView.maskImage` rendered from `CALayer`, clear hosting layer, `animationBehavior = .none`, pre-show layout pass, and `invalidateShadow()`, eliminating the initial square outline flash and bottom corner white bleed.
  - Made the status panel capturable and hover-snappable during region screenshots by adding it to `visibleOwnCapturableWindows()` and exempting `capturableOwnFloatingWindowIDs` in `ownSystemChromeWindowIDs()` and `shouldIncludeWindowCandidate`.
  - Automatically closed the status panel when opening the full app or switching to any NookBox window (`presentManagedWindow`, local mouse click monitor, and `NSWindow.didBecomeKeyNotification`, ignoring status bar buttons, popup menus, and `SelectionWindow`).
  - **Open Full App** now defaults to the first tab (**General**).
- **Settings & visual contrast polish**:
  - Split the 3 menu bar icon collapse options out of **Basic** into a dedicated **Menu Bar Icon Collapse** subsection in General Settings.
  - Upgraded the thermal status badge (`Normal / Warm / High`) to dynamic high-contrast light/dark colors (`#0A6B4A` light / `#4BE3A8` dark) with stronger fill and subtle border, shared across both the status panel and System Monitor.
  - Switched `.pickerStyle(.menu)` pickers to `.tint(Palette.accent)` while preserving `.foregroundStyle(Palette.ink)` (white text in dark mode).
  - Selection border now dynamically follows the active accent color; pressing `Tab` shows a centered local/window snap mode hint (with fixed `promptLayer` coordinate space) and a clear permission hint when Accessibility is unavailable.
  - Styled annotation toolbar description chips with an opaque dark charcoal pill, white text, and subtle border for readability on dark captures.
  - Aligned imported/pasted image editor toolbar with region capture and stopped automatically opening the main window (`2fb63b1`).

#### Cleanup
- Removed 2 duplicate `isLowPowerMode` blocks inside `SystemStatusPopoverView`, consolidated duplicate `thermalTint` definitions onto `SystemThermalStatus`, and removed unused `hasTextInsertionPoint` and its private helpers from `SelectedTextReader.swift` (-117 lines).

## [v0.3.1] - 2026-12-23

### 中文

#### 新功能
- **参考 WonderBox 源码实现 AppleSMC 风扇控制**：
  - 新增 `FanControlService.swift`（参考 `jasonwong1991/WonderBox` 的 `WonderSMC.c` / `FanController.swift`），在主程序入口接入 `FanControlHelper.runIfNeeded()`。
  - 「系统监测 → 风扇」新增「控制模式」卡片，支持 `自动 / 静音 (18%) / 均衡 (48%) / 强劲 (82%) / 自定`（按硬件 `minRPM…maxRPM` 滑块调节）。
  - 使用精确 80 字节原始 SMC 缓冲写入（Apple Silicon 支持 `F{i}md` / `F{i}Md` + `Ftst` 解锁 + `F{i}Tg`，Intel 支持 `FS!` 位掩码 + `F{i}Md` + `F{i}Tg`），仅在用户点击「应用模式」时触发原生管理员授权对话框。
- **新增「强调色」与「跟随系统」默认选项**：
  - 设置页「基础」分区新增 **强调色** 4 圆点实时切换（`海蓝 / 青绿 / 珊瑚 / 靛紫`），`Palette.accent` / `accentDeep` / `accentTop` / `accentSoft` 动态生效于主窗口与菜单栏状态面板。
  - **界面语言**、**外观模式**、**翻译默认目标语言** 未配置时均默认「跟随系统」（`AppLanguage.system` 与 `LanguageChoice.defaultTargets`）。
- **快捷系统控制更新**：
  - 移除 `Wi-Fi` 与 `蓝牙` 开关（同步清理 `CoreWLAN` / `IOBluetooth` 与 `NSBluetoothAlwaysUsageDescription`）。
  - 新增 **合盖不休眠**（读取 `pmset -g` `SleepDisabled`，点击经管理员授权切换 `pmset -a disablesleep 1/0`）与 **自动隐藏菜单栏**（`System Events` 平滑切换 `_HIHideMenuBar`）。

#### 优化与修复
- **暗黑模式下拉菜单文字颜色修复**：全应用 17 处 `.pickerStyle(.menu)` 下拉框补齐 `.foregroundStyle(Palette.ink).tint(Palette.ink)`，暗黑模式下显示白色而非蓝色；状态面板顶层 `.tint` 设为 `Palette.ink`。
- **对比度与细节优化**：
  - 「保持唤醒」右侧下拉箭头显式设为白色，修复浅色/彩色强调色背景下的低对比度问题。
  - 状态面板底部「工具」按钮文字与字重调整为与右侧「退出」一致（`.primary`、`12pt semibold`）。
  - 顶部 Tab 标题改为 **`系统监测`**，移除左侧边栏顶部「系统工具箱 / SYSTEM TOOLKIT」标题块。
  - 移除通用设置中重复的「在菜单栏显示实时系统状态」开关（保留面板与「系统监测 → 概览」中的格式选择器）。

---

### English

#### New Features
- **Added AppleSMC fan control modeled after WonderBox**:
  - Added `FanControlService.swift` (inspired by `jasonwong1991/WonderBox`'s `WonderSMC.c` and `FanController.swift`) and wired `FanControlHelper.runIfNeeded()` in the app entry point.
  - Added a **Control Mode** card under **System Monitor → Fans** supporting `Auto / Quiet (18%) / Balanced (48%) / Performance (82%) / Custom` (per-hardware `minRPM…maxRPM` slider).
  - Writes SMC keys using an exact 80-byte raw buffer (`F{i}md`/`F{i}Md` + `Ftst` unlock + `F{i}Tg` on Apple Silicon; `FS!` bitmask + `F{i}Md` + `F{i}Tg` on Intel), prompting via standard macOS admin authorization only when clicking **Apply Mode**.
- **Added Accent Color picker and Follow System defaults**:
  - Added a 4-swatch **Accent Color** picker (`Blue / Teal / Coral / Purple`) under Settings → General that dynamically updates `Palette.accent` across the main window and status panel.
  - **Language**, **Appearance**, and **Default Translation Target Language** now all default to **Follow System** when unset.
- **Updated quick system controls**:
  - Removed Wi-Fi and Bluetooth toggles (and cleaned up `CoreWLAN`, `IOBluetooth`, and `NSBluetoothAlwaysUsageDescription`).
  - Added **Prevent Lid-Close Sleep** (`pmset -g` / `pmset -a disablesleep 1/0` with admin prompt) and **Auto-Hide Menu Bar** (`System Events` dock preferences).

#### Improvements & Bug Fixes
- **Fixed dark-mode dropdown text color**: Applied `.foregroundStyle(Palette.ink).tint(Palette.ink)` across all 17 `.pickerStyle(.menu)` pickers and switched the status panel root tint to `Palette.ink` so dropdown labels render white in dark mode.
- **Contrast and UI polish**:
  - Explicitly tinted the **Keep Awake** menu chevron white so it stays crisp over every accent color.
  - Matched the status panel footer **Tools** button color and weight with **Quit**.
  - Renamed the tab to **System Monitor** (`系统监测`), removed the sidebar title block, and removed the duplicate **Show live system status in menu bar** toggle from General Settings.

## [v0.3.0] - 2026-12-23

### 中文

#### 新功能
- **新增菜单栏系统状态浮窗（参考 WonderBox & Better365 State）**：
  - 点击菜单栏 NookBox 图标弹出毛玻璃实时状态面板（自定义 `SystemStatusFloatingPanel`，固定于菜单栏下方，适配 macOS 27 `MenuBarAgent`）；右键 / Ctrl+左键或点击底部「工具」保留完整原工具菜单（自动在面板底边下方 `6pt` 弹出，不遮挡底栏）。
  - 实时读取硬件指标（免 root、支持 Apple Silicon 与 Intel）：CPU 占用与核心数、内存占用与已用/总量、磁盘占用与剩余空间、CPU / GPU / SSD 温度（`IOHIDEventSystemClient` / `AppleSMC`）、风扇转速（精确 80 字节 `AppleSMC` 读取，支持待机静音与无风扇机型）、上下行网速、开机时间、省电模式及局域网 IP 一键复制。
  - 内置 **保持唤醒**（`30 分钟 / 1 小时 / 2 小时 / 一直保持` 与实时倒计时）、**优化内存**（可配置 `75% / 80% / 85% / 90%` 自动释放阈值与 60 秒冷却）、**一键安全清理**（扫描用户缓存/日志/临时文件并展示可回收空间与结果横幅）及独立可选的 **菜单栏实时状态显示格式**（`关闭 / CPU + 温度 / CPU + 内存 / 实时网速 / 精简全览`）。
  - 快捷控制 4×2 网格：`Wi-Fi`（`CoreWLAN`）、`蓝牙`（`IOBluetooth` + 标准蓝牙符文图标）、`深色/浅色模式`、`显示/隐藏桌面图标`、`隐藏/显示 Dock`、`锁屏`、`屏保`、`清空废纸篓`。
- **新增主窗口「系统」Tab（SYSTEM TOOLKIT）**：
  - 独立左侧边栏包含 **10 个模块**：`概览`、`内存`（活跃/联动/压缩/缓存分段条、Swap、自动释放）、`CPU`（平均负载、实时曲线、传感器卡片）、`GPU`、`功耗`（电源与电池健康度/循环次数/温度）、`风扇`（转速仪表盘与核心温度传感器网格）、`保持唤醒`、`应用卸载`（关联残留扫描并安全移到废纸篓）、`空间清理`、`磁盘分析`（常用目录占用排行与访达定位）。
  - 仅在「系统」Tab 可见或状态面板展开/开启菜单栏显示时采样，闲置零开销。
- **补全 `Info.plist` 蓝牙隐私权限说明**：添加 `NSBluetoothAlwaysUsageDescription`。

#### 优化与修复
- **桌面整理面板跟随悬浮球与层级优化**：
  - 面板打开及拖动悬浮球时实时跟随：悬浮球在左半屏则面板置于右侧，在右半屏则置于左侧，垂直居中并夹紧在屏幕可见区内；保留用户调整的宽高。
  - 整理面板提升至 `.floating` 层级，悬浮球提升至 `.floating + 1`（始终可点击且不压住截图浮层与菜单）；「映射文件夹」`NSOpenPanel` 设为 `.modalPanel`。
- **长截图拼接优化**（`e181cbf`）：
  - 动态识别任意高度（≥ 1px）的纯色/低纹理固定底边、顶边与闪烁边框，避免在画面中反复贴入灰蓝边框并吞掉正文。
  - 补全行间背景亮度差比较，防止纯色暗条误匹配纯白正文；将干净的 1px 慢滚步进判定为 `.unchanged`；优化预览条带边界消除发虚。
- **修复剪贴板及全局输入框高度异常**：
  - 修复 `InputBoxSurface` 将 `RoundedRectangle` 直接放入 `ZStack` 导致输入框随父容器垂直拉伸的问题，改为 `.background` 绘制（一并修复剪贴板弹窗、主窗口及全部 11 处调用）。

---

### English

#### New Features
- **Added menu bar System Status panel (inspired by WonderBox & Better365 State)**:
  - Left-clicking the NookBox menu bar icon opens a frosted-glass `SystemStatusFloatingPanel` pinned beneath the menu bar (reliable under macOS 27 `MenuBarAgent`); right-click / Ctrl-click or the bottom **Tools** button opens the full classic menu cleanly `6pt` below the panel footer.
  - Real-time, rootless hardware monitoring on Apple Silicon and Intel: CPU usage & core count, memory usage & used/total, disk usage & free space, CPU/GPU/SSD temperatures (`IOHIDEventSystemClient` / `AppleSMC`), fan RPM (exact 80-byte `AppleSMC` struct buffer), upload/download speeds, uptime, Low Power Mode badge, and click-to-copy local IP.
  - Includes **Keep Awake** (`30m / 1h / 2h / indefinite` with live countdown), **Optimize Memory** (with optional auto-release at `75% / 80% / 85% / 90%` and 60s cooldown), **Quick Clean** (safe user cache/log/temp scan & cleanup with result banner), and an optional standalone menu bar stats item (`off / CPU+temp / CPU+RAM / network / compact`).
  - 4×2 quick control grid: **Wi-Fi** (`CoreWLAN`), **Bluetooth** (`IOBluetooth` with a native Bluetooth rune icon), **Dark/Light Mode**, **Desktop Icons**, **Dock Auto-Hide**, **Lock Screen**, **Screen Saver**, and **Empty Trash**.
- **Added dedicated `System` tab (SYSTEM TOOLKIT) in the main window**:
  - Sidebar with **10 modules**: `Overview`, `Memory` (segmented breakdown, swap, auto-release), `CPU` (load averages, live sparkline, sensors), `GPU`, `Power` (battery health, cycle count, temp), `Fans` (RPM gauge + sensor grid), `Keep Awake`, `App Uninstaller` (discovers related leftovers and moves safely to Trash), `Space Cleanup`, and `Disk Analyzer` (home folder breakdown with Finder reveal).
  - Polling runs only while the panel or `System` tab is visible (or menu bar stats are enabled), with zero idle overhead.
- **Added `NSBluetoothAlwaysUsageDescription`** to `Info.plist`.

#### Improvements & Bug Fixes
- **Desktop Organizer panel now follows the floating orb with improved layering**:
  - Opens and follows live as the orb drags: right of the orb on the left half of its display, left of the orb on the right half, vertically centered and clamped inside `visibleFrame` while preserving panel size.
  - Raised the board panel to `.floating` and the orb to `.floating + 1`, and set the Add Mapped Folder `NSOpenPanel` to `.modalPanel`.
- **Scroll capture stitching optimization** (`e181cbf`):
  - Dynamically detects thin/flat static headers, footers, and flashing borders (>= 1px) so viewport gutters are no longer stamped mid-image or eating scrolling text.
  - Added row background difference checks to prevent flat dark bars from matching flat white rows, treated clean 1px slow steps as `.unchanged`, and rendered preview strips with contiguous non-overlapping integer Y bounds.
- **Fixed clipboard and app-wide input box height**:
  - Moved `InputBoxSurface`'s `RoundedRectangle` fill from a greedy `ZStack` child into `.background`, fixing stretched search/input boxes in Clipboard and all 11 call sites.

## [v0.2.12] - 2026-12-22

### 中文

#### 优化项
- **全应用输入框可点击性与焦点体验优化**：
  - 新增通用输入框容器 `InputBoxSurface`，将空白内边距与边框区域纳入点击聚焦范围，不再需要精确点中文字区域才能出现光标。
  - 「新增/编辑变量」「新建/编辑快捷操作」弹窗补齐 `@FocusState`、打开自动聚焦与切换选项时的焦点迁移，并显示主题色焦点描边。
  - 同步优化设置页、剪贴板、工具箱、快捷工具、桌面整理与快捷键输入框的点击面与焦点反馈。
- **全应用按钮点击热区优化**：
  - 新增 `FullHitPlainButtonStyle`，为 17 个视图文件中 78 处缺少 `.contentShape(...)` 或背景放在按钮外侧的控件补齐完整点击区域，并修复 3 个自定义 `ButtonStyle`。
  - 小图标按钮统一扩大至 `22–24pt` 点击面。

#### 修复的 Bug
- **修复长截图慢速滚动仍提示「滚动过快」或丢失内容**：
  - 修复手动滚动模式与远程桌面模式下丢弃 30 FPS 流中间桥接帧的问题，所有流式帧统一经 `acceptWithBridge` 尝试拼接。
  - 长截图拼接新增固定页眉（`fixedHeader`）排除与 Pass 2.5 内部最长连续匹配搜索，修复选区包含固定工具栏、底部细边框或阴影时慢滚直接判定 `noOverlap` 的问题。
  - 修复 `SCStream` 取整尺寸与裁剪矩形 `integral` 之间的 1px 舍入偏差导致流式帧被静默丢弃的问题（改为向上取整并钳制裁剪区域）。
- **修复二维码识别复制后未关闭截图框选**：
  - 点击二维码结果「复制」或打开链接后，自动收起二维码结果窗与截图框选状态；复制时同时恢复原应用焦点。

---

### English

#### Improvements
- **App-wide input focus and clickability improvements**:
  - Added a shared `InputBoxSurface` container so padding and border areas focus the field instead of requiring a precise click on the text itself.
  - Added `@FocusState`, auto-focus on open, focus handoff when switching modes, and accent focus rings to the Add/Edit Variable and New/Edit Quick Action sheets.
  - Improved hit areas and focus feedback for fields in Settings, Clipboard, Toolbox, Quick Tools, Desktop Organizer, and shortcut inputs.
- **App-wide button hit-area audit**:
  - Added `FullHitPlainButtonStyle` and fixed 78 controls across 17 view files that lacked `.contentShape(...)` or placed backgrounds outside the button, plus 3 custom `ButtonStyle`s.
  - Enlarged small icon buttons to at least `22–24pt` hit targets.

#### Bug Fixes
- **Fixed slow scrolling screenshots still reporting "scrolled too fast" or dropping content**:
  - Stopped manual and remote-desktop mode from discarding intermediate 30 FPS bridge frames; every streamed frame now goes through `acceptWithBridge`.
  - Added fixed-header (`fixedHeader`) exclusion and a Pass 2.5 longest contiguous inner match search, fixing `noOverlap` failures when the selection includes a fixed toolbar or a thin bottom border/shadow.
  - Fixed 1px rounding mismatch between `SCStream` integer sizing and the `integral` crop rect that silently dropped stream frames (now rounds up and clamps the crop).
- **Fixed capture overlay staying open after copying QR code results**:
  - Copying a QR payload or opening a link now dismisses the QR result panel and the active capture overlay; copying also restores focus to the previous app.

## [v0.2.11] - 2026-12-22

### 中文

#### 优化项
- **优化远程桌面长截图（Windows App 等）**：
  - 自动识别远程桌面客户端（`Windows App`、`ToDesk`、`UU远程`、屏幕共享 / VNC、Parsec、RustDesk、AnyDesk、TeamViewer、向日葵、Citrix、Horizon 等），本地原生应用策略保持不变。
  - 自动滚动在远程桌面下改用离散滚轮刻度（`units: .line`、无阶段、单格间隔 `50ms`），并支持 `(.hid, .discreteLine)` → `(.hid, .continuousPixel)` → `(.pid, .discreteLine)` → `(.pid, .continuousPixel)` 多路回退与有效路径记忆。
  - 针对 H.264 / AVC / ClearCodec 压缩噪点、静止远端光标及闪烁底栏新增 Pass 3 抗压缩匹配（保留左侧行号不裁剪，基于整体匹配率与早停机制，且反向回看仅走严格 Pass 1/2 防止误阻断回滚恢复）。
  - 滚动后轮询等待远端画面变化（最长 `1100ms`）与渐进渲染稳定，手动模式同样支持帧稳定等待与 `acceptWithBridge` 桥接，状态栏提示「远程桌面模式」。

#### 修复的 Bug
- **修复远端禁用复制时快捷键复制导致剪贴板 / 主界面卡死**：
  - 新增受控后台超时读取器 `PasteboardReadRunner`（独立线程、并发上限 `2`），避免延迟承诺或受阻的 `pboard` IPC 阻塞 `@MainActor` 或耗尽 Swift 协作线程池。
  - `ClipboardSnapshot.read` 优先读取核心格式并支持 `deadline` 截断。
  - 剪贴板轮询（`poll` / `captureCurrent` / `prepareForDisplay`）、划词翻译备份与读取（`textFromSelectionCopy`）及「翻译剪贴板」（`translateClipboard`）全部改为异步无阻塞超时读取；超时后跳过该 `changeCount`、连续超时退避冷却并在新复制到达后自动恢复，同时给出友好提示。
  - `pruneMedia()` / `discardUnpublishedMedia(_:)` 改为基于内存维护的文件集合，不再在主线程同步读取系统剪贴板。

---

### English

#### Improvements
- **Optimized scrolling screenshots inside remote desktop apps (Windows App, etc.)**:
  - Added automatic remote-client detection (`Windows App`, `ToDesk`, `UURemote`, Screen Sharing / VNC, Parsec, RustDesk, AnyDesk, TeamViewer, Sunlogin, Citrix, Horizon, etc.) while keeping local native apps unchanged.
  - Switched remote auto-scroll to discrete wheel notches (`units: .line`, phase-less, `50ms` spacing) with multi-path fallback across `(.hid, .discreteLine)` → `(.hid, .continuousPixel)` → `(.pid, .discreteLine)` → `(.pid, .continuousPixel)` that remembers the working path.
  - Added a Pass 3 lossy-codec matcher for remote desktops that tolerates H.264/AVC/ClearCodec ringing, stationary remote cursors, wider scrollbars, and flickering footers while preserving left-edge line numbers and preventing false `.backwards` hits from blocking gap recovery.
  - Added adaptive post-scroll change polling (up to `1100ms`) and progressive-frame settling for both automatic and manual remote capture, with a `远程桌面模式` status hint.

#### Bug Fixes
- **Fixed clipboard / UI freeze when remote desktop disables copying**:
  - Added `PasteboardReadRunner` (dedicated threads capped at `2` concurrent workers) so stalled/promised `pboard` IPC never blocks `@MainActor` or starves Swift's cooperative pool.
  - Updated `ClipboardSnapshot.read` to prioritize core formats and honor a read `deadline`.
  - Moved clipboard polling (`poll` / `captureCurrent` / `prepareForDisplay`), selection-copy backup/read (`textFromSelectionCopy`), and `translateClipboard` onto non-blocking timed reads with per-`changeCount` skipping, consecutive-timeout cooldown, automatic recovery, and a timeout alert suggesting screenshot OCR/translation.
  - Switched `pruneMedia()` / `discardUnpublishedMedia(_:)` to track known clipboard file URLs in memory instead of performing synchronous main-thread `pboard` reads.

## [v0.2.10] - 2026-12-21

### 中文

#### 更新项
- **新增程序坞窗口预览（参考 iDock）**：悬停底部 / 左侧 / 右侧或自动隐藏的 Dock 应用图标，实时展示窗口缩略图（基于 ScreenCaptureKit），支持单击切换或恢复最小化窗口、悬停卡片左上角关闭 / 最小化 / 全屏、顶部退出应用、悬停延迟与缩略图尺寸配置。
- **新增桌面整理功能（参考 DeskX）**：无损按 8 类自动分组展示桌面文件（支持搜索、折叠、双击打开、访达定位、移到废纸篓）、支持映射任意外部文件夹工作区、可撤销一键归档、一键隐藏/显示系统桌面图标以及可调节透明度的右侧快捷悬浮球（支持原生流畅拖拽并记忆位置）。
- **启动台新增快速访问网址**：直接输入网址、域名（如 `github.com`）或 `localhost:3000` 回车用默认浏览器打开，支持 `web` 标签模式与常用网址收藏管理（设置 → 效率工具 → 启动台 → 常用网址）。
- **快捷键添加器升级为全功能自动检索**：新增「系统与桌面」分类及 10 项后续功能（屏幕取色、PDF 工具、二维码生成、图片水印、代码语言转换、收起/展开菜单栏图标、开关程序坞窗口预览、显示/隐藏桌面整理、一键整理桌面、显示/隐藏桌面图标），并将「添加快捷键」升级为带实时搜索的弹窗，自动覆盖所有功能。

#### 修复的 Bug
- 修复 Vision OCR `TextRecognition.CRImageReaderError` 报错：加入三级自动降级流水线（标准 `.accurate` + 小图放大 → 标准化 8-bit sRGB + CPU `.accurate` → `.fast`），并将底层异常转换为友好提示。
- 修复程序坞预览浮窗在鼠标移开后不自动消失的问题（移除轮询重置倒计时与 SwiftUI `.onHover` 状态卡住，直接按实时光标位置与异步竞态守卫控制显隐）。
- 修复桌面整理悬浮球与整理窗口无法拖动的问题，改用纯 AppKit 同步事件跟踪拖拽并持久化窗口与悬浮球位置。

---

### English

#### What's New
- **Added Dock Window Preview (iDock-inspired)**: Hover over Dock icons (bottom, left, right, or auto-hidden) for live Retina thumbnails via ScreenCaptureKit, with one-click window switching/restore, close/minimize/fullscreen controls, app quit button, hover delay, and thumbnail size settings.
- **Added Desktop Organizer (DeskX-inspired)**: Non-destructive 8-category desktop board with filtering, collapsible groups, external mapped folder workspaces, reversible one-click archiving, desktop icon visibility toggle, and a draggable translucent floating orb with remembered positions.
- **Added Quick URL access in Launcher**: Type any URL, domain (e.g. `github.com`), or `localhost:3000` to open directly in the default browser; adds `web` mode and persisted Quick URL bookmarks under Settings → Tools → Launcher.
- **Upgraded Add Shortcut to a searchable all-feature picker**: Added the `System & Desktop` category and 10 shortcut actions (color picker, PDF tools, QR generator, watermark, code converter, menu bar collapse toggle, Dock preview toggle, desktop organizer toggle, organize desktop now, desktop icons toggle) inside a live-searchable popover generated dynamically from `CustomHotkeyAction.allCases`.

#### Bug Fixes
- **Fixed Vision OCR `TextRecognition.CRImageReaderError`**: Added a 3-stage fallback pipeline (standard `.accurate` with tiny-crop upscaling → normalized 8-bit sRGB + CPU `.accurate` → `.fast`) with friendly error messages.
- **Fixed Dock preview staying visible after moving cursor away**: Eliminated timer-reset loop, stopped relying on sticky SwiftUI `.onHover`, and added live-cursor guards against async pop-up races.
- **Fixed Desktop Organizer orb and board dragging**: Replaced SwiftUI drag overlays with pure AppKit synchronous event tracking and persisted board frame / orb position.

## [v0.2.9] - 2026-12-21

### 中文

#### 优化项
- 更新截图工具栏图标：
  - **翻译**：`character.bubble` → `translate`（`文 / A`）
  - **文字**：移除字母 `T` 特判，统一改为 `square.and.pencil`（方框 + 斜铅笔）
  - **编号**：`number.circle` → `list.number`（`1 — / 2 — / 3 —`）

#### 修复的 Bug
- 修复飞书未读消息无红点标记的问题：补全飞书真实 Bundle ID（`com.bytedance.macos.feishu`、`com.larksuite.larkApp`），新增 `isMessagingBundle(_:)` 关键词匹配（排除输入法及 helper/renderer 等子进程），并在隐藏名单包含子进程（如 `.helper`）时自动回溯到对应主应用读取角标。

---

### English

#### Improvements
- **Updated screenshot annotation toolbar icons**:
  - **Translate**: `character.bubble` → `translate` (`文 / A`)
  - **Text**: Removed the literal `"T"` override and switched to `square.and.pencil`
  - **Number**: `number.circle` → `list.number`

#### Bug Fixes
- **Fixed missing unread red dot for Feishu/Lark**: Added `com.bytedance.macos.feishu` and `com.larksuite.larkApp`, added keyword matching via `isMessagingBundle(_:)` (excluding input methods and helper/renderer sub-processes), and mapped hidden `.helper` sub-processes back to their parent app when polling unread badges.

## [v0.2.8] - 2026-12-21

### 中文

#### 修复的 Bug
- 修复微信等已收起应用有新消息时，`< | [N]` 收缩箭头上不显示红点标记的问题：
  - 将未读红点与更新红点直接合成绘制到 `< | [N]` 的 `NSImage` 中（自动适配深浅及 `.vibrantDark` 毛玻璃外观），避免 macOS 27 `MenuBarAgent` 裁剪或跳过 `NSStatusBarButton` 子视图。
  - 将未读检测升级为 3 路合并（LaunchServices `StatusLabel` → Dock `AXStatusLabel` 路径/本地化名/文件名匹配 → 微信/飞书/QQ/钉钉/企业微信/Slack/Telegram/Discord/Teams/邮件/信息等应用的菜单栏 `AXExtrasMenuBar` 未读数字解析，自动过滤 `0`、`7°C`、`100%`、`12:17`），即使关闭了 Dock 角标也能正确触发提示。
  - 收起扫描完成时立即触发一次未读检测，减少等待延迟。

---

### English

#### Bug Fixes
- **Fixed missing unread red dot on the collapse arrow for WeChat and other hidden apps**:
  - Rendered both the unread message dot and update dot directly into the composite `< | [N]` `NSImage` (adapting to `.darkAqua` / `.vibrantDark` appearances) so macOS 27 `MenuBarAgent` cannot clip or skip `NSStatusBarButton` subviews.
  - Upgraded unread detection to a 3-source pipeline: LaunchServices `StatusLabel` (zero extra permissions), Dock `AXStatusLabel` (matching by app path, localized name, and bundle filename), and `AXExtrasMenuBar` unread count parsing for major messaging apps (WeChat, Feishu/Lark, QQ, DingTalk, WeCom, Slack, Telegram, Discord, Teams, Mail, Messages) while filtering out `0`, temperatures, percentages, and timestamps.
  - Triggered an immediate unread check right after collapse scanning finishes.

## [v0.2.7] - 2026-12-21

### 中文

#### 更新项
- 新增菜单栏图标收缩功能（双引擎适配 macOS ≤ 26 与 macOS 27+）：
  - **macOS 27+**：采用原生白名单机制（`MenuBarClientCore`）并在 NookBox 图标紧左侧渲染配对的 `< | [N]` 收缩/展开箭头，彻底避免独立状态栏项被系统丢到最左侧或过宽分隔线被踢出菜单栏；单击 `<` / `>` 直接收起或展开左侧图标，右键弹出收缩菜单（展开/收起、自动重新收起、偏好设置），单击 `[N]` 照常打开主菜单。
  - **macOS ≤ 26**：使用公开的 `NSStatusItem` 分隔线方案（`max(500, min(最宽屏宽 × 2, 10_000))`），macOS 26 自动按屏幕边缘/刘海安全区动态计算宽度，并保留图标错位检测与 `⌘` 拖动引导。
- 新增被收起应用未读消息红点提醒：收起期间后台通过已有辅助功能权限读取被隐藏应用的 Dock 角标（支持飞书、微信、QQ、钉钉、Slack、Telegram、邮件、信息等），箭头右上角显示独立小红点，悬停提示与右键菜单显示具体应用和未读数量，展开后自动清除。
- 菜单栏收缩稳定与权限兜底：支持无闪烁白名单切换、`MenuBarAgent` 重启自动恢复、无隐藏项时自动释放、macOS 27.4+ 拒绝错误码识别、`/Applications` 路径检查及设置页分类引导（4 种语言）。

#### 修复的 Bug
- 修复 macOS 27.2+ 点击 `< | [N]` 左侧箭头仍弹出下拉菜单的问题：`MenuBarAgent` 转发的 `event.locationInWindow` 会被固定在按钮中心，现优先使用真实屏幕鼠标坐标 `NSEvent.mouseLocation` 换算点击区域。
- 修复应用图标生成问题：改用系统 `iconutil` 生成标准 `.icns` 并先清理过期 iconset 文件，避免系统设置里 16×16 / 32×32 小图标花屏。

---

### English

#### What's New
- **Added dual-engine menu bar icon collapsing (macOS ≤ 26 & macOS 27+)**:
  - **macOS 27+**: Uses a native `MenuBarClientCore` allow-list assertion paired with an adjacent `< | [N]` arrow control next to the NookBox icon so the toggle never drifts to the far left and oversized separators are never evicted. Left-clicking `<` / `>` collapses or expands icons to the left; right-clicking opens collapse options; clicking `[N]` opens the main NookBox menu as usual.
  - **macOS ≤ 26**: Uses the public `NSStatusItem` separator engine (`max(500, min(widestScreen × 2, 10_000))`) with dynamic notch/edge fitting on macOS 26 and `⌘`-drag arrangement guidance.
- **Added unread message badge indicators for collapsed apps**: While collapsed, NookBox checks Dock badges (`AXStatusLabel`) using the existing Accessibility permission for hidden apps (Feishu/Lark, WeChat, QQ, DingTalk, Slack, Telegram, Mail, Messages, etc.). A dedicated red dot appears on the collapse arrow with app names and counts in the tooltip and right-click menu, clearing automatically when expanded.
- **Reliability and localized guidance**: Flicker-free assertion swaps, `MenuBarAgent` restart recovery, automatic release when nothing is hidden, macOS 27.4+ refusal detection, `/Applications` install check, and categorized Settings guidance across 4 languages.

#### Bug Fixes
- **Fixed arrow clicks opening the dropdown menu on macOS 27.2+**: `MenuBarAgent` pins forwarded `event.locationInWindow` values to the button center, so hit-testing now prefers the real screen cursor via `NSEvent.mouseLocation`.
- **Fixed app icon encoding**: Switched `scripts/icon.swift` to clean stale iconset files and encode `.icns` via `iconutil` so 16×16 / 32×32 icons render cleanly in System Settings.

## [v0.2.6] - 2026-12-19

### 中文

#### 更新项
- 新增有道翻译、百度翻译与腾讯翻译：翻译引擎顺序调整为「谷歌 → 有道 → 百度 → 腾讯 → AI 翻译 → Apple 离线翻译」，全链路接入双栏翻译、划词翻译、原图渐进式翻译、启动台变量命名翻译与设置页连接测试，密钥加密存储于本机 `ai-keys.json`。
- 截图识别文字快捷键静默直达剪贴板：默认快捷键调整为 `⌥S`（Option+S）；通过快捷键触发时不再打开文字识别窗口，识别结果直接写入系统剪贴板并在屏幕底部居中弹出非抢焦点 HUD 提示（识别中 / 已复制 N 字 / 未识别到文字 / 失败原因，自动消失）。

#### 优化项
- 权限拖拽小窗改为纵向卡片布局（`268 × 158`）：放大应用图标至 `54 × 54`，图标、应用名与说明文字上下居中排列，拖动体验更直观。
- 访达扩展设置顺序调整：操作范围为「所有文件夹」时将「完整磁盘访问」移至「右键增强」上方。
- 缓存自动清理周期默认调整为 3 天（自动清理超过 3 天的截图历史、录屏草稿与临时缓存，不清理配置）。
- 双栏翻译窗口顶部 6 引擎选择器改为紧凑下拉菜单，避免窄窗口溢出，并补齐未配置密钥的引擎提示。

---

### English

#### What's New
- **Added Youdao, Baidu, and Tencent Translate**: Ordered engines as **Google → Youdao → Baidu → Tencent → AI → Apple Translate**, wired across text, selection, progressive image, and launcher variable-naming translation with Settings configuration, connection tests, and encrypted local credential storage in `ai-keys.json`.
- **Silent OCR-to-clipboard shortcut (`⌥S`)**: Changed the default screenshot OCR shortcut from `⌥⇧O` to `⌥S` (Option+S). Triggering OCR via shortcut now skips the OCR workspace window, copies recognized text straight to the clipboard, and shows a compact non-activating floating HUD toast (progress, copied character count, empty, or error).

#### Improvements
- **Vertical permission drag companion card**: Redesigned the floating drag companion below System Settings into a `268 × 158` centered vertical card with a larger `54 × 54` app icon, app name, and caption.
- **Finder Extension settings order**: Moved Full Disk Access above Right-click Enhancements when scope is set to All Folders.
- **3-day default cache cleanup**: Changed `AppModel.cacheRetentionDays` from 45 days to 3 days for screenshots, recording drafts, and temporary update caches.
- **Compact provider menu in translation workspace**: Replaced the 6-item segmented bar with a compact dropdown menu so narrow windows stay clean and show tailored setup prompts for unconfigured providers.

## [v0.2.5] - 2026-12-19

### 中文

#### 优化项
- 精简系统权限设置界面：移除「打开设置」按钮并将「前往开启」统一改为「去授权」，同时移除设置页内联的 `NookBox.app` 拖拽与「定位应用」行（保留打开系统设置后自动贴边弹出的悬浮拖拽小窗）；弹窗引导状态改为应用级记录，切换页签不重置。

#### 修复的 Bug
- 修复全局快捷键偶发无法激活的问题：
  - 将快捷键录制状态升级为按 Token 追踪的 `HotkeyCaptureState`，并在失焦、切回其他应用、关闭/最小化设置窗口及切换页签时自动退出录制并恢复全局热键，防止录制状态卡死导致全部快捷键失效。
  - 新增休眠前注销、唤醒后延迟恢复重试、会话激活重注册，以及物理键盘布局变更时的防抖重注册，解决菜单栏后台应用在休眠唤醒或切换输入布局后热键失效的问题（日常中英文切换不触发无谓重绑）。
  - 增加热键 `signature` 校验与 `OSStatus` 失败日志记录，启动或切回应用时自动重试注册失败的热键，并在退出时完整清理监听与录制退出热键。

---

### English

#### Improvements
- **Cleaner System Permissions UI**: Removed the redundant "Open Settings" button, renamed "Enable" to "Authorize" across permission prompts and localizations, and removed the inline `NookBox.app` drag / "Reveal App" row from Settings (the floating drag companion below System Settings remains active). Per-session prompt state now lives on `AppModel` so switching tabs does not reset it.

#### Bug Fixes
- **Intermittent global hotkey activation failures**:
  - Replaced the single boolean recording flag with token-based `HotkeyCaptureState` tracking, and automatically cancelled hotkey recording on window resign-key, close, miniaturize, app deactivation, and tab switches so global shortcuts can no longer get stuck unregistered.
  - Added `willSleep` unregister, delayed `didWake` recovery with retry, `sessionDidBecomeActive` re-registration, and debounced re-registration when the physical keyboard layout changes (ignoring routine Chinese/English IME toggles) to prevent stale Carbon hotkeys in this `LSUIElement` menu bar app.
  - Verified hotkey event `signature`, tracked registered refs by ID, logged registration failures with `OSStatus` via `os.Logger`, retried failed bindings on launch and activation, and cleaned up observers and `recordingEscapeHotkey` on termination.

## [v0.2.4] - 2026-12-19

### 中文

#### 更新项
- 权限授权引导升级：支持直接拖动 `NookBox.app` 图标添加至系统权限列表；点击「前往开启」后当「系统设置」打开时，会在系统设置正下方自动贴边弹出悬浮拖拽小窗，把应用图标向上一拖即可完成添加，添加或授权生效后小窗自动消失。

#### 优化项
- 长截图快滚采集重构：升级为 30 FPS `SCStream` 持续流采集与 12 帧有界桥接队列，大幅提升手动滚轮 / 触控板快速滚动时的连续拼接能力；缩略预览改为按条带直接缩放绘制，消除滚动过程中的周期性卡顿。
- 长截图匹配与窗口稳定性增强：新增抗右侧悬浮滚动条干扰与亚像素抖动的两阶段拼接匹配（单帧最大跨度放宽至视口高度 90%），容忍 ScreenCaptureKit 瞬时单帧波动避免意外中断关闭窗口，并将选区蓝框与控制条层级提升至浮动窗口之上。
- 修正权限引导弹窗顺序：首次点击「前往开启」时先弹出 macOS 原生授权提示窗，由用户点击「打开系统设置」后再跳转至对应权限页，不再抢先覆盖系统提示。

---

### English

#### What's New
- **Drag-to-add permission companion**: Drag `NookBox.app` directly into macOS System Settings privacy lists instead of clicking `+` and browsing folders. When System Settings opens after requesting Screen Recording, Accessibility, or Full Disk Access, a compact non-activating companion bar automatically docks below System Settings for one-motion drag-and-drop and auto-dismisses once added or granted.

#### Improvements
- **30 FPS streaming scroll capture**: Upgraded long screenshot capture to a 30 FPS `SCStream` pipeline with a 12-frame bridge buffer so brisk mouse-wheel or trackpad flicks keep continuous overlap, and switched live preview rendering to direct scaled strip drawing to eliminate periodic stutter during scrolling.
- **More resilient scroll stitching & window handling**: Added two-pass matching that handles right-edge macOS overlay scrollbars, subpixel antialiasing jitter, and jumps up to 90% of the viewport height; tolerated transient ScreenCaptureKit frame errors instead of aborting the capture window; and raised the capture overlay above floating target windows.
- **Cleaner permission prompt order**: Clicking Enable now triggers the native macOS authorization dialog first so users can click "Open System Settings" from the system prompt without System Settings jumping ahead of it.

## [v0.2.3] - 2026-12-19

### 中文

#### 优化项
- 截图与图片复制提速：复制截图与水印图片时仅写入 PNG（系统自动按需转换 TIFF），确认截图时仅编码一次并复用给剪贴板与截图历史，显著加快高分屏截图复制速度并大幅降低剪贴板历史磁盘占用。

#### 修复的 Bug
- 修复飞书等 Electron / 浏览器应用划词翻译失效问题：改用独立修饰键状态的 HID 通道发送 `⌘C`，发送前短暂等待快捷键修饰键松开以防按键冲突，首次无响应时自动通过进程通道重试一次（剪贴板已变化时不重复复制）；辅助功能仅暴露空光标或原剪贴板不可回读时不再直接放弃。
- 修复自动长截图滚动无响应问题：改用完整的触控板相位手势序列（`began → changed… → ended`，清空修饰键防止误缩放），在自动开始和暂停继续时自动将光标移入截图区域以保证 HID 滚动命中目标窗口，无滚动时立即在 HID 与进程通道间切换重试并记忆有效通道。

---

### English

#### Improvements
- **Faster screenshot and image copy**: Copy screenshots and watermarked images as PNG only (macOS provides `public.tiff` on demand), and encode confirmed screenshots once to share the same PNG bytes between the pasteboard and screenshot history, noticeably speeding up Retina copies and shrinking clipboard history payloads.

#### Bug Fixes
- **Selection translation in Feishu and Electron apps**: Send `⌘C` through the HID event tap with an isolated event source after briefly waiting for held shortcut modifiers to release, retry once via the process queue when the first event is dropped (never retrying once the pasteboard changes), and no longer bail out when Accessibility only exposes an empty caret or the previous clipboard cannot be read back.
- **Automatic scroll capture reliability**: Deliver each scroll step as a complete modifier-free trackpad gesture (`began → changed… → ended`), place the pointer inside the captured area when automatic scrolling starts or resumes so HID scroll events hit the target scroll view, and immediately alternate between HID and per-PID delivery on no-movement steps while remembering the working path.

## [v0.2.2] - 2026-12-17

### 中文

#### 更新项
- 剪贴板悬停预览：鼠标停留在文字条目上可查看完整文字（长文本自动滚动）；图片、GIF 与视频条目停留即可预览图片、动画 GIF 和静音循环视频。
- 剪贴板置顶：新增置顶按钮、右键菜单与 `⌘P` 快捷键；置顶条目固定在最前，重启后保留，且不受自动清理、过期清理和数量上限影响。
- 品牌升级为 NookBox：应用名称、包标识、可执行文件、脚本、文档与测试全面迁移至 NookBox；首次启动自动迁移旧设置目录、偏好设置、AI Key、配置备份与剪贴板媒体文件，旧版本地签名清单和配置导出仍可兼容使用。

### English

#### What's New
- **Clipboard hover previews**: Hover over a text entry to read the full content (long text scrolls); hover over image, GIF, or video entries to preview the image, animated GIF, or a muted looping video.
- **Clipboard pinning**: Pin or unpin entries from the row button, context menu, or `⌘P` shortcut. Pinned entries stay at the top, persist across launches, and are protected from automatic cleanup, expiry, and history limits.
- **NookBox rebrand**: The app name, bundle identifier, executable, scripts, docs, and tests have moved from Shiguang to NookBox. On first launch, existing settings directories, preferences, AI keys, configuration backups, and clipboard media are migrated automatically, while legacy signing manifests and configuration exports remain compatible.

## [v0.2.1] - 2026-12-17

### 中文

#### 更新项
- 录屏新增音频录制支持：录制 MP4 时默认开启系统声音（自动排除 NookBox 自身音效），并在控制条提供系统声音与麦克风独立开关，支持录制前、暂停时与录制中途无缝切换；暂停续录及中途切换音频拼接后完整保留音轨与音画同步。
- 录屏新增实时画笔与标注功能：支持在录制过程中直接在选区画面上绘制画笔、箭头、矩形、椭圆（`Shift` 锁定比例/角度），提供 6 色色板、3 档线宽、撤销/重做与一键清空，绘制内容直接录入视频/GIF 且不抢占被录制应用焦点；再次点击当前工具或按 `Esc` 即可切回鼠标穿透操作屏幕。

#### 优化项
- 精简录屏浮动控制条：移除与绿色 `✓` 重复的「停止并复制」按钮，保留暂停/继续、取消与完成并复制，操作更清爽直观。

---

### English

#### What's New
- **Audio recording for MP4 screen capture**: System audio is now enabled by default (automatically excluding NookBox's own sounds), with independent System Audio and Microphone toggles on the recording bar. Audio can be toggled before starting, while paused, or mid-recording with seamless segment concatenation that preserves audio tracks and A/V sync.
- **Live drawing & annotations during recording**: Draw directly over the recording region with Pen, Arrow, Rectangle, and Ellipse (hold `Shift` to lock aspect ratio or 45° angles), complete with 6 preset colors, 3 stroke widths, Undo/Redo, and Clear. Strokes are recorded directly into the MP4/GIF without stealing focus from the app being recorded; click the active tool again or press `Esc` to return to click-through mode.

#### Improvements
- **Streamlined recording control bar**: Removed the redundant "Stop and copy" button (duplicate of the green `✓` button), leaving a cleaner Pause/Resume, Cancel, and Finish & Copy layout.

## [v0.2.0] - 2026-12-17

### 中文

#### 更新项
- 启动台新增 macOS「系统设置」全局搜索：支持直接通过中文、英文、拼音、首字母或同义词检索 Wi-Fi、蓝牙、网络、VPN、电池、显示器/分辨率、外观/深色模式、键盘/输入法、触控板、声音、辅助功能、登录项与扩展、时间机器等全部常用系统设置面板，以及录屏权限、辅助功能权限、自动化、完全磁盘访问、防火墙等「隐私与安全性」常用子项深链。
- 支持使用 `系统设置 键盘` / `settings wifi` 前缀检索与浏览，并自动发现 `/Library/PreferencePanes` 与 `~/Library/PreferencePanes` 中的第三方扩展面板，回车或 `⌘1~⌘9` 一键直达对应设置页。

#### 优化项
- 全面优化区域框选后的拉伸调整体验：
  - 修复底部浮动工具栏上方透明提示区（`hoverSpace`）遮挡选区底边与底角的问题，确保四边与四角均可顺畅抓取拉伸。
  - 将选区边框、手柄与尺寸胶囊重绘升级为纯 Core Animation GPU 图层，消除拖拽时的全屏 CPU 重绘卡顿。
  - 修正原位画布抢占选区内侧拉伸光标的问题，拖拽期锁定拉伸光标并高亮当前边线与手柄；拉伸/移动期间自动隐藏浮动工具栏、松手即时复位。
  - 扩大外侧抓取与四角捕获热区，小选区按比例保留居中移动区，贴边选区手柄自动内缩防裁切，并修复已有标注/翻译时拉伸画布不同步的问题。

---

### English

#### What's New
- **macOS System Settings search in Launcher**: Search all major System Settings panes (Wi-Fi, Bluetooth, Network, VPN, Battery, Displays/Resolution, Appearance/Dark Mode, Keyboard/Input Sources, Trackpad, Sound, Accessibility, Login Items & Extensions, Time Machine, etc.) plus popular Privacy & Security deep links (Screen Recording, Accessibility, Automation, Full Disk Access, Firewall, FileVault, etc.) using Chinese, English, Pinyin, initials, or synonyms.
- **Prefix browsing & third-party `.prefPane` discovery**: Use prefixes like `系统设置 键盘` or `settings wifi` to filter settings directly, and automatically discover third-party preference panes in `/Library/PreferencePanes` and `~/Library/PreferencePanes`. Press Enter or `⌘1~⌘9` to jump straight to the target pane.

#### Improvements
- **Much smoother region-selection resizing**:
  - Fixed the floating toolbar's transparent tooltip space (`hoverSpace`) blocking the bottom edge and bottom corners of the selection.
  - Migrated selection borders, resize handles, and the size badge to pure Core Animation GPU layers to eliminate full-screen CPU redraw stutter during drag.
  - Fixed the in-place canvas stealing resize cursors along the inner border, locked resize cursors and active edge/handle highlights during drag, and automatically hid the floating toolbar while dragging.
  - Expanded outer edge/corner hit zones, preserved a proportional center drag zone on tiny selections, inset handles along screen edges so they are never clipped, and kept annotated/translated canvases synced while resizing.

## [v0.1.10] - 2026-12-16

### 中文

#### 更新项
- 工具箱「PDF」模块新增页面内容编辑：可直接点击 PDF 中的文字修改内容、字号、颜色、加粗/斜体，或点击图片进行替换、拖动移动、等比缩放、等比适应/填充裁剪及删除，并支持插入新文字与新图片。
- PDF 内容修改支持实时画布预览、右侧属性面板与覆盖保存/导出合并，编辑缩略图同步刷新；撤销快照同时恢复内容修改、页面结构与当前页。
- PDF 内容编辑支持按页自动识别文字行与图片对象、自动采样背景与文字颜色、长文本自动换行，并兼容页面旋转、页面重排、删除与合并后的编辑状态同步。
- 文字与图片修改采用底色覆盖后重绘的方式，导出后原文字可能仍保留在 PDF 文本提取层中，页面显示与打印结果以新内容为准。

#### 优化项
- 优化 PDF 画布缩放与渲染：修复页内坐标变换在放大超过 100% 时的缩放上限，使缩放、平移、旋转页编辑与缩略图渲染保持一致。

---

### English

#### What's New
- **PDF text & image content editing**: Click any detected text line in the PDF toolbox to edit text, font size, color, bold, or italic; click any image to replace, drag to move, proportionally resize, switch fit/fill crop mode, or delete; insert new text and images directly onto any page.
- **Live preview, export flattening & unified undo**: Real-time canvas rendering, right-hand inspector panel, synced page thumbnails, save/export/split flattening, and unified undo snapshots covering content edits, page reordering, and active page.
- **Smart per-page detection**: Automatically detects text lines and embedded/Form XObject images, samples background and ink colors, wraps long text, and keeps per-page edit state synced across page rotation, reordering, deletion, and merging.
- *Note*: Edits are rendered by covering the original area with the sampled background color and drawing the new content on top; exported PDFs may retain legacy text in the underlying text layer while visual rendering and printing reflect the edited content.

#### Improvements
- **PDF canvas zoom & coordinate transform fix**: Removed the 100% cap on page coordinate scaling so zooming above 100%, panning, rotated-page editing, and thumbnail rendering stay consistent.

## [v0.1.9] - 2026-12-16

### 中文

#### 更新项
- 工具箱「JSON 编辑」新增对象 `{...}` 与数组 `[...]` 原生折叠展开功能：行号槽支持点击 `⌄`/`›` 折叠单个块，折叠后展示可点击展开的 `⋯ N 项 / N 字段` 胶囊，工具栏提供一键「折叠/展开」全部；定位搜索命中或编辑覆盖折叠区时自动展开对应块，且不修改源文本。
- 工具箱「JSON 编辑」新增「一键脱敏」功能：自动识别并掩码手机号、身份证号、邮箱、银行卡号、IPv4 地址、Token/密钥及密码、姓名、地址等敏感字段。
- 工具箱「代码/文本比对」全面升级为支持 **2 列 / 3 列**（默认 2 列）的全宽并排对照视图：支持行内字符级差异高亮、差异处信息摘要（行号范围与变更类型）、**「上一处 / 下一处」** 快速滚动定位行、点击任意差异行聚焦、`仅看差异` 过滤开关，以及 3 列模式下的左改/右改/同步修改/三方冲突检测。

#### 修复的 Bug
- 修复 JSON 搜索匹配不全与命中高亮不可见的问题：兼容全角/半角标点与大小写检索，修复高亮图层被当前行背景遮挡，并在折叠胶囊中包含搜索命中时展示琥珀色提示。
- 修复离开 JSON 搜索框或编辑区后鼠标光标仍停留在输入（I-beam）样式的问题，改为按实际悬停区域动态切换箭头、手型与输入光标。
- 修复代码/文本比对下方差异区在 macOS SwiftUI 下异常收缩居中的布局问题。

---

### English

#### What's New
- **Native JSON folding**: Fold and expand `{...}` objects and `[...]` arrays from gutter chevrons (`⌄`/`›`) with clickable `⋯ N items / N keys` pills and toolbar Expand/Collapse All. Jumping to a search match or editing across a folded region automatically unfolds it without mutating the source text.
- **One-click JSON desensitization**: Automatically detects and masks phone numbers, ID numbers, emails, bank cards, IPv4 addresses, tokens/secrets/passwords, names, and addresses.
- **2-way & 3-way Code/Text Diff**: Full-width side-by-side comparison (2-column default, switchable to 3-column) with inline character-level highlights, diff summaries, **Prev / Next** navigation, click-to-focus diff rows, `Diffs Only` filter, and 3-way conflict detection.

#### Bug Fixes
- Fixed incomplete JSON search matching and hidden highlights (now supports full-width/half-width punctuation, case-insensitive matching, proper highlight layering, and amber badges on folded pills containing matches).
- Fixed the mouse cursor remaining stuck as an I-beam after leaving the JSON search field or editor.
- Fixed the diff summary pane collapsing and centering unexpectedly in macOS SwiftUI.

## [v0.1.8] - 2026-12-16

### 中文

#### 修复的 Bug
- 修复启动台在 NookBox 运行期间无法搜到新安装或刚下载软件的问题：新增对 `/Applications`、`~/Applications`、`~/Downloads`、`~/Desktop` 等目录的文件系统实时监听与目录修改时间签名检测，新装软件或刚在下载目录解压出的 `.app` 无需重启即可立即检索到，并补充去空格检索词匹配。

#### 优化项
- 优化自动检查更新与菜单栏小红点提示：引入 GitHub API `If-None-Match`（ETag）条件请求（`304` 零限流开销），将后台静默检查周期缩短至 30 分钟，并支持启动失败 45 秒自动重试、休眠唤醒补查、打开菜单栏补查与开启开关立即检查；发现新版本时确保菜单栏图标右上角清晰置顶显示小红点。
- 优化截图框选清爽体验：默认改为零卡顿整窗识别（关闭默认子元素频闪乱跳，需要时按 `Tab` 临时切换），移除底部常驻快捷键提示横幅，隐藏拖拽前乱跳的应用名角标与拖拽中不可点的 8 个手柄，并将选区边框与暗角精简为更轻盈利落的 `1.5pt` 蓝线与柔和暗角。

---

### English

#### Bug Fixes
- **Live Launcher app discovery**: Fixed newly installed or downloaded `.app` bundles not appearing in Launcher until restart by watching `/Applications`, `~/Applications`, `~/Downloads`, and `~/Desktop` with filesystem watchers and modification-time signatures, plus space-stripped keyword matching.

#### Improvements
- **Smarter auto-update checks & menu bar badge**: Added GitHub API `If-None-Match` (ETag) conditional requests (zero rate-limit cost on `304`), shortened silent polling to 30 minutes, and added 45-second startup retry, wake-from-sleep checks, and menu-open checks with a crisp top-right update dot on the menu bar icon.
- **Cleaner region selection**: Defaulted to lag-free whole-window snapping (press `Tab` on demand for sub-element snapping), removed the persistent bottom shortcut banner, hid pre-drag jittery app-name badges and inactive mid-drag handles, and refined the selection border to a crisp `1.5pt` accent line with a subtle dimming veil.

## [v0.1.7] - 2026-12-16

### 中文

#### 优化项
- 大幅优化从 GitHub 检查与下载更新的速度：移除原先主线程逐字节下载循环，改为后台原生分块流式写入；新增直连与多组加速镜像 64 KB 竞速择优、4 路 HTTP Range 分段并行下载、优先读取 GitHub API 内嵌 SHA-256 摘要（免去额外请求）及镜像异常自动回退直连，完整校验与签名保护不变。
- 优化启动台独立取色：改为透明无激活、无弹窗动画浮层，仅局部刷新取色卡片脏矩形，不再抢占焦点或覆盖重绘桌面画面，彻底消除取色时屏幕内其他软件窗口抖动的问题。
- 调整默认全局快捷键为更顺手的组合：区域截图 `⌥A`、截图识别文字 `⌥⇧O`、截图并翻译 `⌥T`、翻译剪贴板 `⌥C`、划词翻译 `⌥D`、剪贴板历史 `⌥V`、启动台 `⇧SPACE`（首次安装及点击「恢复默认」生效）。

---

### English

#### Improvements
- **Much faster GitHub updates**: Replaced the main-thread byte-by-byte download loop with background chunked streaming, 64 KB direct-vs-mirror racing, 4-way parallel HTTP Range downloads, inline GitHub API SHA-256 digest verification, and automatic direct fallback while keeping full checksum and signature checks.
- **Jitter-free Launcher color picker**: Converted the eyedropper overlay to a non-activating, animation-free transparent panel with dirty-rect card redraws, eliminating window flicker in background apps.
- **More comfortable default hotkeys**: Updated defaults to Region Capture `⌥A`, Capture OCR `⌥⇧O`, Capture & Translate `⌥T`, Translate Clipboard `⌥C`, Translate Selection `⌥D`, Clipboard History `⌥V`, and Launcher `⇧SPACE` (for fresh installs and "Restore Defaults").

## [v0.1.6] - 2026-12-16

### 中文

#### 更新项
- 截图选区增强交互：拖拽时支持按住 `Space` 平移选区、`Shift` 锁定 1:1 正方形、`Option` 中心对称缩放；支持 `D` 恢复上次选区、`⌘A` / `F` 全屏选中、`Tab` 切换元素/窗口识别、滚轮切换重叠窗口、方向键微调光标，以及框选后 `⌥+方向键` 精细调框、双击选区外确认复制与右键选区外取消。
- 工具箱「图片水印」去除模式新增「智能无损 / 遮挡修补」切换，同时覆盖半透明水印的无损还原与不透明遮挡水印的局部修补。

#### 修复的 Bug
- 修复菜单栏发现新版本时小红点超出图标可视区域被裁切的问题，现清晰显示在菜单栏图标右上角，并在菜单栏「检查更新」项添加醒目提示图标；同时修复定时后台检查在已有待更新版本后不再继续发现更新版本的问题。
- 修复极淡（5%–8%）平铺水印与 JPEG 压缩平铺水印识别失效、框选较大面积（30%–80%）居中水印无法去除、以及智能无损模式涂抹正文文字时可能误伤正文的问题。
- 修复截图拖拽框选完成后画布背景异常变黑的问题。

#### 优化项
- 升级截图选区视觉样式：高对比度双层描边、悬浮边角高亮、统一柔和暗角遮罩与尺寸/应用名角标，保持无放大镜、取色器与十字准线的清爽框选体验。
- 移除 OCR 文字识别、文字翻译、工具箱等独立窗口顶部的主题切换按钮，统一收拢至偏好设置管理。

---

### English

#### What's New
- **Enhanced selection interactions**: Hold `Space` to pan while dragging, `Shift` to lock a 1:1 square, `Option` to expand from center; press `D` to recall the last region, `⌘A`/`F` for full display, `Tab` to toggle element/window snap, scroll wheel to cycle overlapping windows, arrow keys to nudge, `⌥+Arrows` to resize, double-click to copy, and right-click outside to cancel.
- **Watermark removal modes**: Added "Smart Lossless / Inpaint Patch" switching in Image Watermark removal to handle both semi-transparent and opaque watermarks.

#### Bug Fixes
- Fixed the menu bar update dot being clipped outside the status item bounds and fixed periodic checks stopping after discovering a first pending release.
- Fixed detection of very faint (5%–8%) and JPEG-compressed tiled watermarks, large (30%–80%) centered watermarks, and accidental text damage under Smart Lossless brushing.
- Fixed the selection canvas background occasionally turning black after drag-selecting.

#### Improvements
- Upgraded selection chrome with high-contrast double borders, hover handle highlights, and a unified subtle dimming veil.
- Consolidated theme switching into Preferences by removing redundant header toggles from OCR, Translation, and Toolbox windows.

## [v0.1.5] - 2026-12-15

### 中文

#### 更新项
- 工具箱新增「PDF」模块：支持文件/图片转 PDF，以及页面旋转、重排、文字标注、加水印、页面提取与元数据修改。
- 工具箱新增「图片水印」模块：支持添加自定义文字水印（平铺/居中/四角等）与全图/局部无损去水印，并支持直接粘贴图片或从剪贴板图片分类一键选图。
- 工具箱新增「语言转换」模块：支持 JS ↔ TS、Java ↔ Go 等常见语言及 JSON 数据模型互转。
- 工具箱「JSON」模块新增代码/文本差异比对（Diff）与 AI 一键修复 JSON 功能。
- 右键增强新增「新建自定义后缀文件」与「显示/隐藏隐藏文件」操作。

#### 修复的 Bug
- 修复图片无损去水印在平铺水印边缘、文字旁、侧边栏交界处及单个大字水印残留痕迹/空心描边的问题，同时修复彩色平铺水印易被正文行距干扰的问题。
- 修复截图选区拖拽拉伸时出现轻微抖动的问题。
- 修复右键增强中已添加的第三方软件在列表里仍显示灰色的问题。
- 修复未置顶的划词翻译窗口点击桌面空白处或其他软件窗口不会自动关闭的问题。

#### 优化项
- 将「超级右键」统一更名为「右键增强」。
- 优化偏好设置界面布局：外观模式、界面语言等切换统一改为下拉选择，并将相关入口整合至通用设置。
- 优化二维码识别弹窗：点击复制后自动提示并关闭窗口，鼠标悬浮在链接上显示下划线且单击即可打开默认浏览器。
- 精简窗口置顶入口：仅保留划词翻译的窗口置顶按钮，移除其余窗口多余的置顶操作。

---

### English

#### What's New
- **PDF Toolbox**: Convert files/images to PDF and rotate, reorder, annotate, watermark, extract pages, and edit metadata.
- **Image Watermark Toolbox**: Add custom text watermarks (tiled, centered, corners) and perform full-image or region lossless watermark removal with paste and clipboard image-picker support.
- **Code Language Converter**: Convert between JS ↔ TS, Java ↔ Go, Python, Swift, and JSON data models.
- **JSON Diff & AI Repair**: Added code/text diffing and one-click AI JSON repair inside the JSON toolbox.
- **Finder Context Menu additions**: Added "New File with Custom Extension" and "Show/Hide Hidden Files".

#### Bug Fixes
- Fixed residual halos and hollow outlines in lossless watermark removal along edges, text, sidebars, and large single watermarks, as well as line-spacing interference on colored tiled watermarks.
- Fixed slight jitter when dragging and resizing screenshot selections.
- Fixed added third-party apps appearing grayed out in Finder Actions settings.
- Fixed unpinned Selection Translation popups failing to dismiss when clicking outside.

#### Improvements
- Renamed Finder extension branding consistently to "右键增强" (Finder Actions).
- Streamlined Preferences with dropdown selectors for appearance and language under General settings.
- Polished the QR code result popover with copy confirmation + auto-close and clickable underlined links.
- Kept window pinning focused on Selection Translation and removed redundant pin controls elsewhere.

## [v0.1.4] - 2026-12-14

### 中文

#### 更新项
- 启动台新增屏幕取色：输入 `color` / `取色` / `qs` 回车即可进入紧凑型页面取色放大镜，点击像素后自动复制 `#HEX` 色值到剪贴板并弹出结果提示。
- 二维码识别结果弹窗支持自由拖动，方便避开画面内容查看与操作。

#### 修复的 Bug
- 修复在启动台、剪贴板、划词翻译等 NookBox 浮窗打开时按截图快捷键无法截图的问题，同时避免快捷键字符误输入到搜索框。
- 修复启动台输入 `xt` 等变量命名指令时意外弹出 macOS 苹果翻译语言包下载提示的问题。
- 修复工具箱二维码生成器使用颜色选择器后，输入框内文字颜色被意外改变以及点击空白处选色板未收起的问题。
- 修复二维码识别结果弹窗默认出现在选区内部、遮挡二维码内容的问题。
- 修复 GitHub Actions 构建 DMG 时在 macOS 15 Runner 上可能出现镜像损坏的问题。

#### 优化项
- 优化启动台页面取色放大镜为更小巧紧凑的像素网格浮窗，并支持屏幕边缘自动翻转防裁切。
- 精简截图工具栏：移除「更多功能」中的遮盖、填充矩形/椭圆以及截图框选工具栏中的取色入口。
- 统一仓库与软件内 GitHub 地址为 `youcanyoudonocannobb/NookBox`，并将后续 GitHub Release 说明改为按更新项、修复的 Bug 与优化项展示。

---

### English

#### What's New
- **Launcher screen color picker**: Type `color` / `取色` / `qs` to launch a compact pixel-grid loupe that copies `#HEX` to the clipboard with a confirmation toast.
- **Draggable QR code popover**: Drag the QR recognition result popover freely so it never gets in the way.

#### Bug Fixes
- Fixed capture hotkeys failing (or typing stray characters into the search bar) when Launcher, Clipboard, or Selection Translation panels were open.
- Fixed variable-naming commands (such as `xt`) unexpectedly triggering macOS Apple Translation language-pack download prompts.
- Fixed QR generator color picker tinting input text and failing to close on outside click.
- Fixed the QR result popover spawning inside the selection and covering the QR code.
- Fixed macOS 15 GitHub Actions runner DMG corruption during release packaging.

#### Improvements
- Refined the screen color picker into a compact pixel-grid loupe with automatic screen-edge flipping.
- Streamlined the capture annotation toolbar by removing rarely used tools.
- Unified repository links to `youcanyoudonocannobb/NookBox` and adopted structured categorized release notes.

## [v0.1.3] - 2026-12-14

### 中文

#### 更新项
- 启动台升级支持多屏跟随定位、本地文件即时搜索、电源/会话系统指令（睡眠、锁屏、息屏、关机、重启、退出登录、屏保、清空废纸篓）及本机 IP 查询。
- 新增工具箱「二维码生成」模块，支持输入链接或文本并自定义样式导出二维码。
- 截图支持冻结画面捕捉外部右键菜单，原图翻译升级为分批渐进式渲染。

---

### English

#### What's New
- **Upgraded Launcher**: Added multi-display cursor-aware placement, instant local file search (Spotlight + directory scan), system power/session actions (Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, Screen Saver, Empty Trash), and local IP lookup.
- **QR Code Generator**: Added a QR code generator in Toolbox with customizable styles.
- **Frozen menu capture & progressive image translation**: Freeze displays before selection so external right-click menus stay capturable, and render in-place image translations progressively in batches.

## [v0.1.2] - 2026-12-14

### 中文

#### 更新项
- 支持截图钉住到桌面（支持滚轮缩放与右键菜单）、台前调度（Stage Manager）兼容及应用内自动检查更新。
- 支持自定义 OCR 快捷键与自定义快捷操作模板，启动台新增 uTools 风格子指令标签模式。
- 访达右键增强新增二级传输菜单与多格式压缩菜单。

---

### English

#### What's New
- **Window pinning, Stage Manager & auto-updater**: Pin screenshots on top of the desktop with scroll-wheel zoom, improved Stage Manager focus handling, and added built-in GitHub update checking.
- **Custom hotkeys & Launcher tag modes**: Added customizable OCR/quick-action shortcuts and uTools-style inline tag sub-modes in Launcher.
- **Finder Actions enhancements**: Added two-level transfer menus and multi-format compression actions.

## [v0.1.1] - 2026-12-12

### 中文

#### 更新项
- 翻译引擎新增 Google 翻译支持，并支持启动台与快捷操作结果自动粘贴至目标应用光标处。

#### 修复的 Bug
- 修复翻译服务切换与粘贴焦点恢复相关的若干细节问题。

---

### English

#### What's New
- Added Google Translate support alongside AI and Apple Translation, plus automatic paste-at-caret for Launcher and Quick Action outputs.

#### Bug Fixes
- Fixed translation provider switching and focus-restoration edge cases when pasting back into the active app.

## [v0.1.0] - 2026-12-12

### 中文

#### 更新项
- NookBox 首个正式版本发布：集成区域截图与标注、截图贴图、长截图滚动拼接、MP4/GIF 录屏、OCR 文字识别、二维码识别、原图/划词/文本翻译、剪贴板历史、效率启动台、编解码工具箱、配置导入导出与访达右键增强。

---

### English

#### What's New
- Initial public release of **NookBox** for macOS 15+ (Apple Silicon): region screenshot & annotations, pinned screenshots, scrolling long screenshots, MP4/GIF screen recording, Vision OCR, QR code scanning, in-place/selection/text translation, clipboard history, Spotlight-style Launcher, developer encoding toolbox, configuration backup import/export, and Finder right-click actions.
