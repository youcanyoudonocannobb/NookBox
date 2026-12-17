<div align="center">
  <img src="docs/brand/nookbox.png" alt="NookBox 标志" width="104">
  <h1>NookBox</h1>
  <p><strong>原生 macOS 菜单栏全能工具箱：集截图标注、带音频与实时画笔的录屏、PDF 内容编辑、本机 OCR、多引擎翻译、剪贴板历史、智能启动台、开发工具箱、图片水印与访达右键增强于一身。</strong></p>
  <p>
    <a href="README.md">English</a> · <strong>简体中文</strong>
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/NookBox/releases/latest"><img src="https://img.shields.io/github/v/release/youcanyoudonocannobb/NookBox?style=flat-square&color=0C6EF3" alt="最新版本"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple" alt="macOS 15+ Apple Silicon">
    <img src="https://img.shields.io/badge/Swift%206-AppKit%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6 AppKit & SwiftUI">
    <img src="https://img.shields.io/badge/第三方依赖-零依赖-10B981?style=flat-square" alt="零第三方依赖">
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/NookBox/releases/latest"><strong>下载最新 DMG</strong></a> ·
    <a href="#界面与动图演示">动图演示</a> ·
    <a href="#默认全局快捷键">快捷键</a> ·
    <a href="docs/BUILDING.md">源码编译</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="NookBox 录屏动图演示：在录屏画面上实时绘制画笔、箭头、矩形与椭圆，悬浮控制条展示音频开关与跳动的计时器" width="860">
</p>

> 早期版本曾名为 **PawShot**。NookBox 沿用相同的 Bundle ID 与配置目录，升级时原有配置无缝保留。

## 核心能力一览

纯 **SwiftUI + AppKit** 原生构建（零第三方包依赖），常驻菜单栏却足够轻量，一站替代多款效率小工具：

| 模块 | 核心功能 |
| --- | --- |
| **截图与标注** | 框选区域或点选窗口（兼容台前调度，也支持直接截取 NookBox 偏好设置）。默认整窗吸附、按 `Tab` 切换子元素吸附，冻结画面模式可捕捉外部右键菜单。支持矩形、椭圆、直线、单/双箭头、画笔、荧光笔、序号气泡、文字（无背景/描边/高亮）、模糊与像素马赛克、吸色器；任意标注可再次选中移动、拉伸或按 `pt` 精调。选区增强交互：拖拽时 `Space` 平移、`Shift` 锁定 1:1 正方形、`Option` 中心对称缩放、`D` 恢复上次选区、`⌘A`/`F` 全屏选中、滚轮切换重叠窗口、方向键微调（框选后 `⌥+方向键` 精细调框）、双击选区外复制、右键选区外取消，GPU 图层手柄让拉伸更顺滑。支持一键**钉在桌面**（滚轮缩放、悬浮调透明度、双击或 `Esc` 关闭）。 |
| **录屏与实时画笔** | 选区录制 **带音频的 MP4** 或 **GIF**。MP4 默认开启**系统声音**（自动排除 NookBox 自身音效），悬浮控制条提供**系统声音**与**麦克风**独立开关，录制前、暂停时或录制中途均可无缝切换并保持音画同步。**实时画笔**支持在录制过程中直接在选区画面上绘制画笔、箭头、矩形、椭圆（`Shift` 锁定比例/45° 角），提供 6 色色板、3 档线宽、撤销/重做与一键清空；绘制内容直接录入 MP4/GIF 且不抢占被录制应用焦点，再次点击当前工具或按 `Esc` 即可切回鼠标穿透。精简悬浮控制条支持拖动、暂停/继续、取消与完成并复制，录完秒进剪贴板。 |
| **滚动长截图** | 支持自动滚动、手动滚动以及**长按 `S` 滚动**，右侧实时查看拼接预览。 |
| **本机 OCR 与二维码** | 基于本机 Vision 引擎离线识别**纯文本**、**表格**（支持复制 Markdown / 导出 CSV）、**公式**（LaTeX）以及**二维码**（可拖动结果弹窗，识别链接后一键用默认浏览器打开）。 |
| **多引擎与原图翻译** | 默认使用**谷歌翻译**，同时内置本机 **Apple 翻译** 与 **AI 翻译**（兼容 `OpenAI Chat`、`OpenAI Responses`、`Claude Messages`、`Claude Messages Bearer`、`Gemini`，支持一键读取 **Magpie** / **Claude Code（CC Switch）** 配置并自动拉取模型列表）。支持自动识别语种、8 种目标语言、合并断行、**原图翻译**（分批渐进式渲染）、截图/剪贴板/文本翻译及可置顶的**划词翻译小窗**（兼容原生与 Electron 应用）。 |
| **智能启动台（`⇧Space`）** | 可拖动、可置顶的效率入口，自动跟随鼠标所在屏幕，内置**空格触发模式标签**。搜本地应用（支持中文、英文、拼音、首字母，如 `wx` 秒搜微信），并实时发现运行期间新安装或下载的 `.app`；`/` 搜本地文件（Spotlight + 目录扫描）或直达路径；变量命名 5 种风格（`xt`/`dt`/`snake`/`kebab`/`const`，中文自动译英）；色值互转（`#HEX`/`rgb`/`hsl`）或打开像素网格**屏幕取色器**（`color` / `取色` / `qs`）；时间戳互转（`ts`）；编解码（`b64`/`url`/`uni`/`hex`）；随机测试数据（`random`，12 种生成器）；本机 `ip` 查询；**全局搜索 macOS 系统设置**（Wi-Fi、蓝牙、网络、VPN、电池、显示器、外观/深色模式、键盘、触控板、声音、辅助功能、登录项与扩展、时间机器等）与「隐私与安全性」常用子项深链（录屏、辅助功能、自动化、完全磁盘访问、防火墙等），并自动发现第三方 `.prefPane` 扩展面板，支持中文、英文、拼音、首字母或同义词检索（前缀 `系统设置 …` / `settings …`，`⌘1`–`⌘9` 一键直达）；电源/会话指令（睡眠、锁屏、息屏、关机、重启、退出登录、屏保、清空废纸篓）；所有结果回车即可自动粘贴到当前光标处。 |
| **开发工具箱：JSON、比对、编解码、二维码与语言转换** | **JSON 编辑**支持语法高亮、格式化、压缩、键值排序（升序/降序）、去注释、转义/反转义及 `⌘F`/`⌘G` 增量搜索（兼容全角/半角标点与大小写）。对象 `{…}` 与数组 `[…]` 支持行号槽**原生折叠/展开**、可点击的 `⋯ N 项 / N 字段` 胶囊、一键折叠/展开全部，并在搜索命中或编辑折叠区时自动展开。**一键脱敏**可掩码手机号、身份证号、邮箱、银行卡号、IPv4、Token/密钥/密码、姓名与地址；内置 **AI 修复 JSON**。**代码/文本比对**支持 2 列 / 3 列全宽并排对照、字符级行内高亮、差异摘要、「上一处 / 下一处」定位、点击差异行聚焦、「仅看差异」过滤以及 3 列三方冲突检测。**编码转换**覆盖 Base64（含 URL-safe / JWT）、URL、Unicode、Hex；**二维码生成**支持自定义样式；**语言转换**支持 JS ↔ TS、Java ↔ Go、Python、Swift 及 JSON 数据模型互转。 |
| **PDF 与图片水印工具箱** | **PDF**：文件/图片转 PDF；页面旋转、重排、删除、合并、提取、文字标注、加水印与元数据修改。**PDF 内容编辑**：点击任意识别到的文字行即可修改内容、字号、颜色、加粗/斜体；点击图片可替换、拖动移动、等比缩放、切换等比适应/填充裁剪或删除；支持在任意页面插入新文字与新图片，并提供实时画布预览、右侧属性面板、缩略图同步刷新与统一撤销快照。**图片水印**：添加平铺/居中/四角等自定义文字水印或 Logo 水印，支持字号、旋转角度、颜色、透明度与平铺间距；去除水印支持**智能无损**与**遮挡修补**两种模式，可作用于整图或画笔涂抹区域；支持直接粘贴图片或从剪贴板图片分类选图。 |
| **快捷操作与剪贴板** | **快捷操作**提供 12 项随机数据生成与自定义 `${var}` 模板（含正则变量），结果可自动粘贴到目标应用光标处。**剪贴板历史（`⌥V`）**支持搜索、分类型筛选、光标自动粘贴与 30 天自动清理。 |
| **访达右键增强** | 原生 Finder 扩展（`PawShotFinder`），彩色圆角图标、支持 1/2 层菜单深度：**17 种新建文件模板**（纯文本/Markdown/RTF、标准 `.docx`/`.xlsx`/`.pptx`、JSON/YAML/XML/CSV/SQL、HTML/CSS/JS/TS/Python/Shell）、**新建自定义后缀文件**、**6 种压缩格式**（`ZIP`/`TAR.GZ`/`7Z`/`TAR.XZ`/`TAR.BZ2`/`TAR`）与安全解压、常用目录二级「复制到 / 移动到」、彻底删除（含确认与系统路径保护）、用自定义软件打开、复制路径/文件名、在终端打开，以及显示/隐藏隐藏文件。 |
| **偏好设置、主题语言与应用内自动更新** | 明亮 / 暗黑 / 跟随系统主题、**4 种界面语言**（简体中文 / English / 日本語 / 한국어）、自定义菜单栏图标、主要面板置顶、JSON 配置导入导出（自动排除 API Key、历史内容与系统授权状态），以及在设置页直接检查 GitHub Releases 更新：4 路 HTTP Range 并行下载与镜像竞速、GitHub API SHA-256 校验、30 分钟 ETag 后台静默检查（外加启动重试、休眠唤醒与打开菜单栏补查），有新版本时菜单栏图标右上角显示小红点。 |

## 界面与动图演示

### 带音频与实时画笔的录屏

在任意区域开始录制，并在录制过程中直接实时标注。悬浮控制条展示计时器、系统声音与麦克风开关、暂停/继续、取消与完成并复制；下方画笔抽屉可切换画笔、箭头、矩形与椭圆，提供 6 种颜色、3 档线宽、撤销/重做与清空。按住 `Shift` 可锁定正方形/等比椭圆或 45° 箭头角度；按 `Esc`（或再次点击当前工具）即可把鼠标交还给被录制应用。

<p align="center">
  <img src="docs/screenshots/demo-recording.gif" alt="NookBox 录屏实时画笔动图演示：画笔下划线、椭圆、箭头、矩形、椭圆与对勾依次出现在被录制画面上，计时器同步跳动" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/recording.jpg" alt="NookBox 录屏进行中：带标注的文章区域，下方悬浮控制条展示 MP4 计时器、系统声音、麦克风与实时画笔工具" width="900">
</p>

### 截图与标注

从框选到完成一张带标注的截图：选区交互清爽顺手，任意标注都可再次选中、移动、拉伸或按 `pt` 精调。

<p align="center">
  <img src="docs/screenshots/demo-annotate.gif" alt="NookBox 截图标注动图演示：框选、箭头、编号气泡与像素马赛克" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/annotation-editor.jpg" alt="NookBox 标注编辑器：编号气泡、箭头、矩形高亮、文字标签与工具栏" width="900">
</p>

### 智能启动台：模式标签、变量命名、取色与系统设置搜索

按 `⇧Space` 呼出启动台，输入快捷词加空格即可锁定模式标签，按回车或 `⌘1`–`⌘9` 复制并自动填充到光标位置。

<p align="center">
  <img src="docs/screenshots/zh/demo-launcher.gif" alt="NookBox 智能启动台动图演示：变量命名、色值互转、Base64 编解码与时间戳互转" width="860">
</p>

<p align="center">
  <img src="docs/screenshots/zh/launcher.jpg" alt="NookBox 智能启动台为 coastal trail 生成 5 种变量命名风格" width="900">
  <br>
  <img src="docs/screenshots/zh/launcher-settings.jpg" alt="NookBox 智能启动台搜索「隐私」，列出「隐私与安全性」系统设置子项并支持 ⌘1–⌘5 直达" width="900">
</p>

| 输入示例 | 触发效果 |
| --- | --- |
| `xt ` + `coastal trail` 或中文 | 同时生成小驼峰、大驼峰、下划线、短横线、常量 5 种变量名（支持中文自动译英） |
| `#0C6EF3` 或 `color ` / `取色` / `qs` | 实时色块预览与 `HEX` / `RGB` / `HSL` 互转；取色指令会打开像素网格屏幕取色器并复制 `#HEX` |
| `b64 ` / `url ` / `uni ` / `hex ` | 实时编码与解码 |
| `ts ` + 时间戳或日期 | 10/13 位时间戳、ISO 8601（UTC）与本地时间互转 |
| `random ` / `ip` | 生成姓名、邮箱、手机号、地址、身份证、UUID、强密码，或获取本机 IPv4/IPv6 |
| `/ ` + 文件名或路径 | 通过 Spotlight + 目录扫描搜文件，或回车直达目录 |
| 应用名 / 拼音 / 首字母 | 快速搜索并打开本地软件（如 `wx` → 微信），运行期间新装或刚下载的应用也能立即搜到 |
| `settings wifi` / `系统设置 键盘` / `隐私` | 按中文、英文、拼音、首字母或同义词搜索 macOS 系统设置面板、「隐私与安全性」深链与第三方 `.prefPane`，`⌘1`–`⌘9` 一键直达 |
| 电源与会话指令 | 睡眠、锁屏、息屏、关机、重启、退出登录、屏保与清空废纸篓 |

### PDF 转换与内容编辑

将文件与图片转换为 PDF、重排页面，并直接在页面上编辑内容：点击文字可修改内容、字号、颜色、加粗/斜体；点击图片可替换、拖动移动、等比缩放、切换等比适应/填充裁剪或删除；还可插入新的文字与图片。

<p align="center">
  <img src="docs/screenshots/zh/pdf-editor.jpg" alt="NookBox PDF 内容编辑器：海岸笔记页面上高亮修改后的文字，右侧属性面板与页面缩略图" width="900">
</p>

> 文字与图片修改采用底色覆盖后重绘的方式，导出后原文字可能仍保留在 PDF 文本提取层中，页面显示与打印结果以新内容为准。

### 图片水印：添加与去除

添加平铺、居中或四角文字水印与 Logo 水印，可调字号、旋转角度、颜色、透明度与平铺间距；去除水印支持**智能无损**还原与面向不透明遮挡的**遮挡修补**，可处理整图或画笔涂抹区域。

<p align="center">
  <img src="docs/screenshots/zh/watermark.jpg" alt="NookBox 图片水印工具箱：红色平铺水印预览，以及水印类型、文字、颜色、字号、旋转角度、位置、透明度与平铺间距控件" width="900">
</p>

### 开发工具箱：JSON、折叠、脱敏、比对、编解码等

JSON 编辑器支持对象与数组原生折叠为可点击胶囊、`⌘F` 搜索定位与一键脱敏；代码/文本比对支持 2 列 / 3 列并排对照、字符级高亮与三方冲突检测；此外还有编码转换、二维码生成与语言转换等标签页。

<p align="center">
  <img src="docs/screenshots/zh/toolbox.jpg" alt="NookBox JSON 编辑器：语法高亮、折叠胶囊、NookBox 搜索命中与 AI 修复 JSON" width="900">
  <br>
  <img src="docs/screenshots/zh/diff.jpg" alt="NookBox 三列代码/文本比对：左侧、中间基准与右侧并排对照，支持行内高亮、差异结果与上一处/下一处导航" width="900">
</p>

### 本机表格、公式与文字识别

左侧保留原图，右侧实时重建结构化表格，支持自由切换文字/表格/公式模式、一键复制 Markdown 或导出 CSV。

<p align="center">
  <img src="docs/screenshots/zh/table-ocr.jpg" alt="NookBox 表格识别界面：左侧为原图，右侧为识别重建的三列表格" width="900">
</p>

### 多引擎与原图翻译

顶部一键切换**谷歌翻译**、**Apple 翻译**与自定义 **AI 翻译**；支持自动识别语种、8 种目标语言、合并断行、原图翻译与划词小窗翻译。

<p align="center">
  <img src="docs/screenshots/zh/translate.jpg" alt="NookBox 翻译工作台：支持谷歌、Apple 与 AI 多引擎切换" width="900">
</p>

### 偏好设置、主题语言与应用内自动更新

主要面板均支持置顶；支持明亮/暗黑/跟随系统主题、4 种界面语言（简体中文 / English / 日本語 / 한국어）、自定义菜单栏图标、JSON 配置导入导出，以及在设置页直接检查 GitHub Releases 更新（SHA-256 校验、完整保留所有配置）。

<p align="center">
  <img src="docs/screenshots/zh/settings.jpg" alt="NookBox 通用偏好设置：权限状态、外观语言、菜单栏图标与 v0.2.1 应用内检查更新" width="900">
</p>

## 安装与上手

1. 前往 [最新版发布页](https://github.com/youcanyoudonocannobb/NookBox/releases/latest) 下载 DMG，将 **NookBox.app** 拖入「应用程序」。
2. 打开应用，点击菜单栏图标或按 `⌥A` 开始截图，首次按 macOS 提示授予「屏幕录制」权限。
3. 如需使用划词翻译、自动长截图或启动台/剪贴板光标自动粘贴，请一并开启「辅助功能」权限。
4. 如需使用访达右键增强，在「偏好设置 → 效率工具 → 右键增强」点击「系统设置」启用 NookBox 的访达扩展；需要跨系统目录操作时可按需开启「完整磁盘访问」。

## 默认全局快捷键

| 功能 | 默认快捷键 |
| --- | --- |
| 区域 / 窗口截图 | `⌥A` |
| 截图并识别（OCR） | `⌥⇧O` |
| 截图并翻译 | `⌥T` |
| 剪贴板历史 | `⌥V` |
| 翻译剪贴板 | `⌥C` |
| 划词翻译 | `⌥D` |
| 智能启动台 | `⇧Space` |

所有快捷键均支持录制或手动输入（支持 `Shift+Space`），还可在「偏好设置 → 快捷键」为更多动作（长截图、录屏、GIF、工具箱、快捷操作等 11 项扩展能力）单独绑定快捷键。按 `Esc` 可取消当前框选、退出录屏绘制模式或关闭贴图与浮窗。

## 隐私、存储与备份

- **默认本机运行**：OCR 识字、二维码扫描、剪贴板历史、截图历史、录屏与音频采集全部在本地处理和保存。
- **自动清理空间**：截图与剪贴板历史默认开启 **30 天** 自动清理，临时缓存超过 **45 天** 自动清理。
- **联网翻译说明**：使用谷歌翻译或自定义 AI 翻译时，仅发送你主动触发翻译的文本；Apple 翻译在设备端离线完成。
- **配置备份**：在「偏好设置 → 通用 → 配置备份」可导出或导入 JSON 配置；备份文件会自动排除 API Key、历史内容与系统授权状态。

## 开发与反馈

使用 Swift 6、SwiftUI 与 AppKit 原生构建，零第三方依赖。
[编译、测试与打包指南](docs/BUILDING.md) · [提交问题或建议](https://github.com/youcanyoudonocannobb/NookBox/issues)
