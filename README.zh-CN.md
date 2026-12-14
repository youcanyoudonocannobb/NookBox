<div align="center">
  <img src="docs/brand/nookbox.png" alt="NookBox 标志" width="104">
  <h1>NookBox</h1>
  <p><strong>原生 macOS 菜单栏全能工具箱：集截图标注、录屏与长截图、本机 OCR、多引擎翻译、剪贴板历史、智能启动台、开发工具箱与访达超级右键于一身。</strong></p>
  <p>
    <a href="README.md">English</a> · <strong>简体中文</strong>
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest"><img src="https://img.shields.io/github/v/release/youcanyoudonocannobb/shiguang-screenshot?style=flat-square&color=0C6EF3" alt="最新版本"></a>
    <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple" alt="macOS 15+ Apple Silicon">
    <img src="https://img.shields.io/badge/Swift%206-AppKit%20%2B%20SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6 AppKit & SwiftUI">
    <img src="https://img.shields.io/badge/第三方依赖-零依赖-10B981?style=flat-square" alt="零第三方依赖">
  </p>
  <p>
    <a href="https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest"><strong>下载最新 DMG</strong></a> ·
    <a href="#界面与动图演示">动图演示</a> ·
    <a href="#默认全局快捷键">快捷键</a> ·
    <a href="docs/BUILDING.md">源码编译</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/demo-annotate.gif" alt="NookBox 截图标注动图演示：框选、箭头、编号气泡与像素马赛克" width="920">
</p>

> 早期版本曾名为 **PawShot**。NookBox 沿用相同的 Bundle ID 与配置目录，升级时原有配置无缝保留。

## 核心能力一览

纯 **SwiftUI + AppKit** 原生构建（零第三方包依赖），常驻菜单栏却足够轻量，一站替代多款效率小工具：

| 模块 | 核心功能 |
| --- | --- |
| **截图与标注** | 框选区域或点选窗口（兼容台前调度，也支持直接截取 NookBox 偏好设置）。提供矩形、椭圆、直线、单/双箭头、画笔、荧光笔、序号气泡、文字（无背景/描边/高亮）、模糊与像素马赛克、吸色器；任意标注可再次选中移动、拉伸或按 `pt` 精调。支持一键**钉在桌面**（滚轮缩放、悬浮调透明度、双击或 `Esc` 关闭）。 |
| **录屏与长截图** | 选区录制无声 **MP4** 或 **GIF**，悬浮工具条支持拖动、暂停/继续，录完秒进剪贴板。长截图支持自动滚动、手动滚动以及**长按 `S` 滚动**，右侧实时查看拼接预览。 |
| **本机 OCR 与二维码** | 基于本机 Vision 引擎离线识别**纯文本**、**表格**（支持复制 Markdown / 导出 CSV）、**公式**（LaTeX）以及**二维码**（识别链接后一键用默认浏览器打开）。 |
| **多引擎与原图翻译** | 默认使用**谷歌翻译**，同时内置本机 **Apple 翻译** 与 **AI 翻译**（兼容 `OpenAI Chat`、`OpenAI Responses`、`Claude Messages`、`Claude Messages Bearer`、`Gemini`，支持一键读取 **Magpie** / **Claude Code（CC Switch）** 配置并自动拉取模型列表）。支持**原图翻译**、截图/剪贴板/文本翻译及**划词翻译小窗**（兼容 Electron 应用）。 |
| **智能启动台（`⌥⇧X`）** | 可拖动、可置顶的效率入口，内置**空格触发模式标签**：搜本地应用（支持中文、英文、拼音、首字母，如 `wx` 秒搜微信）、`/` 搜本地文件或跳转路径、变量命名 5 种风格（`xt`/`dt`/`snake`/`kebab`/`const`，中文自动译英）、色值互转（`#HEX`/`rgb`/`hsl`）、时间戳互转（`ts`）、编解码（`b64`/`url`/`uni`/`hex`）、随机测试数据（`random`）、本机 `ip` 查询，回车直接粘贴到当前光标处。 |
| **工具箱、快捷操作与剪贴板** | **开发工具箱**内置 JSON 语法高亮、格式化/压缩/键值排序/去注释/转义及 `⌘F`/`⌘G` 搜索，以及 Base64（含 URL-safe / JWT）、URL、Unicode、Hex 双向编解码。**快捷操作**提供 12 项随机数据生成与自定义 `${var}` 模板。**剪贴板历史（`⌥⇧V`）**支持搜索、分类型筛选、光标自动粘贴与 30 天自动清理。 |
| **访达超级右键** | 原生 Finder 扩展（`PawShotFinder`），彩色圆角图标、支持 1/2 层菜单深度：**17 种新建文件模板**（纯文本/Markdown/RTF、标准 `.docx`/`.xlsx`/`.pptx`、JSON/YAML/XML/CSV/SQL、HTML/CSS/JS/TS/Python/Shell）、**6 种压缩格式**（`ZIP`/`TAR.GZ`/`7Z`/`TAR.XZ`/`TAR.BZ2`/`TAR`）与安全解压、常用目录二级「复制到 / 移动到」、彻底删除（含确认与系统路径保护）、用自定义软件打开、复制路径/文件名、在终端打开。 |

## 界面与动图演示

### 智能启动台与模式标签

按 `⌥⇧X` 呼出启动台，输入快捷词加空格即可锁定模式标签，按回车或 `⌘1`–`⌘5` 复制并自动填充到光标位置。

<p align="center">
  <img src="docs/screenshots/zh/demo-launcher.gif" alt="NookBox 智能启动台动图演示：变量命名、色值互转、Base64 编解码与时间戳互转" width="880">
</p>

| 输入示例 | 触发效果 |
| --- | --- |
| `xt ` + `coastal trail` 或中文 | 同时生成小驼峰、大驼峰、下划线、短横线、常量 5 种变量名（支持中文自动译英） |
| `#0C6EF3` 或 `color ` | 实时色块预览与 `HEX` / `RGB` / `HSL` 互转 |
| `b64 ` / `url ` / `uni ` / `hex ` | 实时编码与解码 |
| `ts ` + 时间戳或日期 | 10/13 位时间戳、ISO 8601（UTC）与本地时间互转 |
| `random ` / `ip` | 生成姓名、邮箱、手机号、地址、身份证、UUID、强密码，或获取本机 IPv4/IPv6 |
| `/ ` + 文件名或路径 | 通过本机索引搜文件，或回车直达目录 |
| 应用名 / 拼音 / 首字母 | 快速搜索并打开本地软件（如 `wx` → 微信） |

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

### 开发工具箱（JSON 与编解码）

内置 JSON 语法高亮、格式化/压缩/排序/转义/去注释以及 `⌘F` / `⌘G` 检索高亮；切至「编码转换」即可进行 Base64（支持 URL-safe 与 JWT）、URL、Unicode、Hex 双向编解码。

<p align="center">
  <img src="docs/screenshots/zh/toolbox.jpg" alt="NookBox 开发工具箱：JSON 语法高亮与 Cmd+F 实时检索" width="900">
</p>

### 偏好设置、主题语言与应用内自动更新

主要面板均支持置顶（Always on Top）；支持明亮/暗黑/跟随系统主题、4 种界面语言（简体中文 / English / 日本語 / 한국어）、自定义菜单栏图标、JSON 配置导入导出，以及在设置页直接检查 GitHub Releases 更新（SHA-256 校验、完整保留所有配置）。

<p align="center">
  <img src="docs/screenshots/zh/settings.jpg" alt="NookBox 通用偏好设置：权限状态、外观语言、菜单栏图标与 v0.1.2 应用内检查更新" width="900">
</p>

## 安装与上手

1. 前往 [最新版发布页](https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/latest) 下载 DMG，将 **NookBox.app** 拖入「应用程序」。
2. 打开应用，点击菜单栏图标或按 `⌥⇧S` 开始截图，首次按 macOS 提示授予「屏幕录制」权限。
3. 如需使用划词翻译、自动长截图或启动台/剪贴板光标自动粘贴，请一并开启「辅助功能」权限。
4. 如需使用访达超级右键，在「偏好设置 → 效率工具 → 超级右键」点击「系统设置」启用 NookBox 的访达扩展；需要跨系统目录操作时可按需开启「完整磁盘访问」。

## 默认全局快捷键

| 功能 | 默认快捷键 |
| --- | --- |
| 区域 / 窗口截图 | `⌥⇧S` |
| 截图并识别（OCR） | `⌥⇧O` |
| 截图并翻译 | `⌥⇧T` |
| 剪贴板历史 | `⌥⇧V` |
| 翻译剪贴板 | `⌥⇧C` |
| 划词翻译 | `⌥⇧D` |
| 智能启动台 | `⌥⇧X` |

所有快捷键均支持录制或手动输入（支持 `Shift+Space`），还可在「偏好设置 → 快捷键」为更多动作（长截图、录屏、GIF、工具箱、快捷操作等 11 项扩展能力）单独绑定快捷键。按 `Esc` 可取消当前框选或关闭贴图与浮窗。

## 隐私、存储与备份

- **默认本机运行**：OCR 识字、二维码扫描、剪贴板历史与截图历史全部在本地处理和保存。
- **自动清理空间**：截图与剪贴板历史默认开启 **30 天** 自动清理，临时缓存超过 **45 天** 自动清理。
- **联网翻译说明**：使用谷歌翻译或自定义 AI 翻译时，仅发送你主动触发翻译的文本；Apple 翻译在设备端离线完成。
- **配置备份**：在「偏好设置 → 通用 → 配置备份」可导出或导入 JSON 配置；备份文件会自动排除 API Key、历史内容与系统授权状态。

## 开发与反馈

使用 Swift 6、SwiftUI 与 AppKit 原生构建，零第三方依赖。
[编译、测试与打包指南](docs/BUILDING.md) · [提交问题或建议](https://github.com/youcanyoudonocannobb/shiguang-screenshot/issues)
