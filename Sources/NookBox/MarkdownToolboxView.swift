import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct MarkdownHeadingItem: Identifiable, Equatable {
    let index: Int
    let level: Int
    let title: String
    var id: String { "h-\(index)" }
}

struct MarkdownStats: Equatable {
    let lines: Int
    let characters: Int
    let words: Int
    let readMinutes: Int
}

enum MarkdownDocumentTools {
    static let sampleDocument = """
    # Trove Markdown 工作台

    欢迎使用内置的 **Markdown 查看与编写** 工具，支持分栏实时预览、大纲目录、格式工具栏、拖入 `.md` 文件打开，以及一键导出 HTML / PDF。

    ## 常用功能

    - [x] **双栏实时预览**：左侧编写，右侧即时渲染
    - [x] **文件管理**：支持新建、打开本地 `.md` 文件、`⌘S` 保存与另存为
    - [x] **导出分享**：支持复制源码、导出独立 HTML 与导出 PDF
    - [ ] 拖放任意 `.md` / `.markdown` 文件到窗口即可直接查看和编辑

    ## 代码块与表格示例

    ```swift
    struct Note {
        let title: String
        let tags: [String]
    }
    ```

    | 快捷键 / 操作 | 说明 |
    | --- | --- |
    | `⌘S` | 保存当前 Markdown 文档 |
    | 顶部工具栏 | 快捷插入标题、粗体、代码块、表格与任务清单 |
    | 大纲目录 | 点击标题快速跳转到预览对应章节 |

    > 提示：你也可以在启动台输入 `md` 或 `markdown` 快速打开此页面。
    """

    static func extractHeadings(from markdown: String) -> [MarkdownHeadingItem] {
        var headings: [MarkdownHeadingItem] = []
        var inFence = false
        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            var hashes = 0
            for ch in trimmed {
                if ch == "#" { hashes += 1 } else { break }
            }
            guard hashes >= 1 && hashes <= 6 else { continue }
            let afterHashes = trimmed.dropFirst(hashes)
            guard afterHashes.first == " " || afterHashes.first == "\t" else { continue }
            let title = afterHashes
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
            guard !title.isEmpty else { continue }
            headings.append(MarkdownHeadingItem(index: headings.count, level: hashes, title: title))
        }
        return headings
    }

    static func stats(of markdown: String) -> MarkdownStats {
        let lines = markdown.isEmpty ? 0 : markdown.split(separator: "\n", omittingEmptySubsequences: false).count
        let chars = markdown.count
        var cjkCount = 0
        var latinWords = 0
        var inLatinWord = false
        for scalar in markdown.unicodeScalars {
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
            if isCJK {
                cjkCount += 1
                if inLatinWord { latinWords += 1; inLatinWord = false }
            } else if CharacterSet.alphanumerics.contains(scalar) {
                inLatinWord = true
            } else if inLatinWord {
                latinWords += 1
                inLatinWord = false
            }
        }
        if inLatinWord { latinWords += 1 }
        let totalWords = cjkCount + latinWords
        let minutes = max(1, Int(ceil(Double(max(1, totalWords)) / 260.0)))
        return MarkdownStats(lines: lines, characters: chars, words: totalWords, readMinutes: minutes)
    }

    static func previewShellHTML(dark: Bool, accentHex: String, initialMarkdown: String) -> String {
        let encodedInitial = jsStringLiteral(initialMarkdown)
        let safeAccent = accentHex.replacingOccurrences(of: "\"", with: "")
        return """
        <!doctype html>
        <html lang="zh-CN" class="\(dark ? "dark" : "")">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <meta name="color-scheme" content="light dark" />
        <style>
          :root {
            color-scheme: light;
            --bg: #ffffff; --surface: #f6f8fb; --ink: #171c26; --secondary: #4c566a; --muted: #7a8599;
            --line: rgba(15,25,46,0.11); --accent: \(safeAccent);
            --accent-soft: color-mix(in srgb, var(--accent) 16%, transparent);
            --code-bg: #f3f5f9;
            --quote-bg: color-mix(in srgb, var(--accent) 7%, transparent);
            --scrollbar-thumb: #7a8599;
            --scrollbar-track: transparent;
            accent-color: var(--accent);
          }
          :root.dark {
            color-scheme: dark;
            --bg: #14171d; --surface: #1c2028; --ink: #eef2f8; --secondary: #a8b3c4; --muted: #7b8698;
            --line: rgba(255,255,255,0.10); --accent: \(safeAccent);
            --accent-soft: color-mix(in srgb, var(--accent) 22%, transparent);
            --code-bg: #1e232d;
            --quote-bg: color-mix(in srgb, var(--accent) 11%, transparent);
            --scrollbar-thumb: #8b96a8;
            --scrollbar-track: transparent;
          }
          * { box-sizing: border-box; }
          ::selection { background: var(--accent-soft); color: inherit; }
          html, pre, .table-wrapper {
            scrollbar-width: thin;
            scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
          }
          @supports not (scrollbar-color: auto) {
            html, pre, .table-wrapper { scrollbar-width: auto; }
            html::-webkit-scrollbar, pre::-webkit-scrollbar, .table-wrapper::-webkit-scrollbar { width: 8px; height: 8px; }
            html::-webkit-scrollbar-thumb, pre::-webkit-scrollbar-thumb, .table-wrapper::-webkit-scrollbar-thumb {
              background: var(--scrollbar-thumb); border-radius: 999px;
            }
            html::-webkit-scrollbar-track, pre::-webkit-scrollbar-track, .table-wrapper::-webkit-scrollbar-track {
              background: var(--scrollbar-track);
            }
          }
          html, body { margin: 0; padding: 0; background: var(--bg); color: var(--ink);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
            font-size: 14px; line-height: 1.72; -webkit-font-smoothing: antialiased; }
          #md-root { max-width: 820px; margin: 0 auto; padding: 22px 28px 48px; }
          h1, h2, h3, h4, h5, h6 { margin: 1.35em 0 0.55em; font-weight: 700; line-height: 1.3; letter-spacing: -0.01em; text-wrap: balance; }
          h1 { font-size: 1.85em; padding-bottom: 0.3em; border-bottom: 1px solid var(--line); margin-top: 0.2em; }
          h2 { font-size: 1.42em; padding-bottom: 0.25em; border-bottom: 1px solid var(--line); }
          h3 { font-size: 1.18em; }
          p { margin: 0.7em 0; text-wrap: pretty; overflow-wrap: break-word; }
          a { color: var(--accent); text-decoration: none; overflow-wrap: anywhere; }
          a:hover { text-decoration: underline; text-decoration-thickness: 1.5px; }
          :where(a, button, .table-wrapper):focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
          code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.88em;
            background: var(--code-bg); padding: 2px 5px; border-radius: 5px; border: 1px solid var(--line); }
          .code-wrap { position: relative; margin: 1em 0; border-radius: 10px; overflow: hidden;
            border: 1px solid var(--line); background: var(--code-bg); contain: layout style; }
          .code-bar { display: flex; justify-content: space-between; align-items: center;
            padding: 5px 10px; font-size: 11px; color: var(--muted); border-bottom: 1px solid var(--line);
            background: var(--surface); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
          .code-copy { border: 1px solid var(--line); background: var(--bg); color: var(--secondary);
            border-radius: 6px; padding: 3px 9px; min-block-size: 24px; font-size: 10.5px; cursor: pointer;
            transition: color .15s ease-out, border-color .15s ease-out; }
          .code-copy:hover { color: var(--accent); border-color: var(--accent); }
          @media (prefers-reduced-motion: no-preference) {
            .code-copy { transition: color .15s ease-out, border-color .15s ease-out, scale .12s ease-out; }
            .code-copy:active { scale: 0.96; }
          }
          pre { margin: 0; padding: 12px 14px; overflow-x: auto; line-height: 1.55; }
          pre code { background: none; border: none; padding: 0; font-size: 12.5px; }
          blockquote { margin: 0.9em 0; padding: 8px 14px; border-left: 3.5px solid var(--accent);
            background: var(--quote-bg); border-radius: 0 8px 8px 0; color: var(--secondary); text-wrap: pretty; overflow-wrap: break-word; }
          blockquote p { margin: 0.3em 0; }
          ul, ol { padding-left: 1.65em; margin: 0.65em 0; }
          li { margin: 0.28em 0; text-wrap: pretty; overflow-wrap: break-word; }
          li.task { list-style: none; margin-left: -1.35em; display: flex; align-items: baseline; gap: 7px; }
          li.task input { accent-color: var(--accent); pointer-events: none; }
          hr { border: none; border-top: 1px solid var(--line); margin: 1.5em 0; }
          .table-wrapper { overflow-x: auto; max-inline-size: 100%; margin: 1em 0;
            border: 1px solid var(--line); border-radius: 8px; contain: layout style; }
          #md-root > .code-wrap:nth-child(n + 8),
          #md-root > .table-wrapper:nth-child(n + 8) {
            content-visibility: auto;
            contain-intrinsic-size: auto none auto 180px;
          }
          table { width: 100%; border-collapse: separate; border-spacing: 0; font-size: 13px; }
          th, td { border-right: 1px solid var(--line); border-bottom: 1px solid var(--line); padding: 8px 11px; text-align: left; }
          th { text-wrap: balance; }
          th:last-child, td:last-child { border-right: none; }
          tbody tr:last-child td { border-bottom: none; }
          thead th { position: sticky; inset-block-start: 0; background: var(--surface); font-weight: 600; z-index: 1; }
          tr:nth-child(even) td { background: rgba(128,128,128,0.035); }
          img { max-width: 100%; height: auto; border-radius: 8px; border: 1px solid var(--line); }
          del { opacity: 0.65; }
          .empty { color: var(--muted); text-align: center; padding: 64px 20px; }
        </style>
        </head>
        <body class="\(dark ? "dark" : "")">
        <main><article id="md-root"></article></main>
        <script>
          document.documentElement.classList.toggle('dark', \(dark ? "true" : "false"));
          function esc(s) { return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;'); }
          function renderInline(raw) {
            const tokens = [];
            const stash = (html) => {
              const id = tokens.length;
              tokens.push(html);
              return `\\u0000TOK${id}\\u0000`;
            };
            let s = raw.replace(/`([^`]+)`/g, (_, c) => stash('<code>' + esc(c) + '</code>'));
            s = s.replace(/!\\[([^\\]]*)\\]\\(([^)\\s]+)(?:\\s+"([^"]*)")?\\)/g, (_, alt, url, title) => {
              const safe = /^(https?:|data:image\\/|file:)/i.test(url) ? url : '';
              return safe
                ? stash(`<img src="${esc(safe)}" alt="${esc(alt)}" title="${esc(title || '')}" loading="lazy" decoding="async" />`)
                : esc(alt);
            });
            s = s.replace(/\\[([^\\]]+)\\]\\(([^)\\s]+)\\)/g, (_, text, url) => {
              const safe = /^(https?:|mailto:|#)/i.test(url) ? url : '';
              return safe
                ? stash(`<a href="${esc(safe)}">${esc(text)}</a>`)
                : esc(text);
            });
            s = esc(s);
            s = s.replace(/\\*\\*(.+?)\\*\\*/g, '<strong>$1</strong>');
            s = s.replace(/__(.+?)__/g, '<strong>$1</strong>');
            s = s.replace(/~~(.+?)~~/g, '<del>$1</del>');
            s = s.replace(/(^|[^\\*])\\*([^\\*\\n]+)\\*(?!\\*)/g, '$1<em>$2</em>');
            s = s.replace(/(^|[^_])_([^_\\n]+)_(?!_)/g, '$1<em>$2</em>');
            s = s.replace(/\\u0000TOK(\\d+)\\u0000/g, (_, i) => tokens[+i]);
            return s;
          }
          function parseMarkdown(md, assignHeadingIDs = true) {
            if (!md || !md.trim()) return assignHeadingIDs ? '<div class="empty">开始编写 Markdown，这里将实时呈现渲染结果</div>' : '';
            const lines = md.replace(/\\r\\n/g, '\\n').split('\\n');
            let html = '', i = 0, headingIdx = 0;
            const splitRow = (line) => line.trim().replace(/^\\|/, '').replace(/\\|$/, '').split('|').map(c => c.trim());
            const isTableSep = (line) => /^\\|?(\\s*:?-+:?\\s*\\|)+(\\s*:?-+:?\\s*)?\\|?$/.test(line.trim());
            while (i < lines.length) {
              const line = lines[i];
              const trim = line.trim();
              if (!trim) { i++; continue; }
              // Fenced code block
              const fenceMatch = trim.match(/^(```+|~~~+)(.*)$/);
              if (fenceMatch) {
                const marker = fenceMatch[1][0].repeat(fenceMatch[1].length);
                const lang = fenceMatch[2].trim();
                let codeLines = []; i++;
                while (i < lines.length && !lines[i].trim().startsWith(marker)) {
                  codeLines.push(lines[i]); i++;
                }
                i++;
                const codeStr = codeLines.join('\\n');
                const encoded = encodeURIComponent(codeStr);
                html += `<div class="code-wrap"><div class="code-bar"><span>${esc(lang || 'code')}</span><button type="button" class="code-copy" data-code="${encoded}">Copy</button></div><pre><code>${esc(codeStr)}</code></pre></div>`;
                continue;
              }
              // Heading
              const hMatch = trim.match(/^(#{1,6})\\s+(.+?)(?:\\s+#+)?\\s*$/);
              if (hMatch) {
                const lvl = hMatch[1].length;
                const idAttr = assignHeadingIDs ? ` id="h-${headingIdx++}"` : '';
                html += `<h${lvl}${idAttr}>${renderInline(hMatch[2])}</h${lvl}>`;
                i++; continue;
              }
              // Horizontal rule
              if (/^([-*_])(?:\\s*\\1){2,}\\s*$/.test(trim)) {
                html += '<hr />'; i++; continue;
              }
              // Blockquote
              if (trim.startsWith('>')) {
                let qLines = [];
                while (i < lines.length && lines[i].trim().startsWith('>')) {
                  qLines.push(lines[i].trim().replace(/^>\\s?/, '')); i++;
                }
                html += '<blockquote>' + parseMarkdown(qLines.join('\\n'), false) + '</blockquote>';
                continue;
              }
              // Table
              if (line.includes('|') && i + 1 < lines.length && isTableSep(lines[i + 1])) {
                const headers = splitRow(line);
                const aligns = splitRow(lines[i + 1]).map(c => {
                  if (c.startsWith(':') && c.endsWith(':')) return 'center';
                  if (c.endsWith(':')) return 'right';
                  return 'left';
                });
                i += 2;
                let thead = '<thead><tr>' + headers.map((h, ci) => `<th scope="col" style="text-align:${aligns[ci]||'left'}">${renderInline(h)}</th>`).join('') + '</tr></thead>';
                let tbody = '<tbody>';
                while (i < lines.length && lines[i].includes('|') && lines[i].trim()) {
                  const cells = splitRow(lines[i]);
                  tbody += '<tr>' + headers.map((_, ci) => `<td style="text-align:${aligns[ci]||'left'}">${renderInline(cells[ci]||'')}</td>`).join('') + '</tr>';
                  i++;
                }
                tbody += '</tbody>';
                html += '<div class="table-wrapper" tabindex="0" role="region" aria-label="Markdown table"><table>' + thead + tbody + '</table></div>';
                continue;
              }
              // Unordered / Task list
              if (/^[-*+]\\s+/.test(trim)) {
                html += '<ul>';
                while (i < lines.length && /^\\s*[-*+]\\s+/.test(lines[i])) {
                  const item = lines[i].replace(/^\\s*[-*+]\\s+/, '');
                  const task = item.match(/^\\[([ xX])\\]\\s+(.*)$/);
                  if (task) {
                    const checked = task[1].toLowerCase() === 'x';
                    html += `<li class="task"><input type="checkbox" ${checked ? 'checked' : ''} /><span>${renderInline(task[2])}</span></li>`;
                  } else {
                    html += `<li>${renderInline(item)}</li>`;
                  }
                  i++;
                }
                html += '</ul>';
                continue;
              }
              // Ordered list
              if (/^\\d+\\.\\s+/.test(trim)) {
                html += '<ol>';
                while (i < lines.length && /^\\s*\\d+\\.\\s+/.test(lines[i])) {
                  const item = lines[i].replace(/^\\s*\\d+\\.\\s+/, '');
                  html += `<li>${renderInline(item)}</li>`;
                  i++;
                }
                html += '</ol>';
                continue;
              }
              // Paragraph
              let pLines = [];
              while (i < lines.length) {
                const t = lines[i].trim();
                if (!t || /^(#{1,6}\\s|```|~~~|>|[-*+]\\s|\\d+\\.\\s)/.test(t)) break;
                if (lines[i].includes('|') && i + 1 < lines.length && isTableSep(lines[i + 1])) break;
                pLines.push(lines[i]);
                i++;
              }
              html += '<p>' + pLines.map(renderInline).join('<br />') + '</p>';
            }
            return html;
          }
          document.getElementById('md-root').addEventListener('click', (e) => {
            const btn = e.target.closest('button.code-copy');
            if (!btn || !btn.dataset.code) return;
            const text = decodeURIComponent(btn.dataset.code);
            try { window.webkit.messageHandlers.mdBridge.postMessage({ action: 'copyCode', text }); } catch {}
            const prev = btn.textContent;
            btn.textContent = 'Copied';
            setTimeout(() => { btn.textContent = prev; }, 1200);
          });
          let __lastMd = null;
          let __rafId = 0;
          let __pendingMd = null;
          function applyMarkdownNow(md) {
            if (md === __lastMd) return;
            __lastMd = md;
            document.getElementById('md-root').innerHTML = parseMarkdown(md);
          }
          window.__setMarkdown = function(md, immediate) {
            if (immediate) {
              if (__rafId) { cancelAnimationFrame(__rafId); __rafId = 0; }
              __pendingMd = null;
              applyMarkdownNow(md);
              return;
            }
            __pendingMd = md;
            if (__rafId) return;
            __rafId = requestAnimationFrame(() => {
              __rafId = 0;
              const next = __pendingMd;
              __pendingMd = null;
              if (next !== null) applyMarkdownNow(next);
            });
          };
          window.__setTheme = function(dark, accent) {
            document.documentElement.classList.toggle('dark', !!dark);
            if (accent) document.documentElement.style.setProperty('--accent', accent);
          };
          window.__scrollToHeading = function(id) {
            const el = document.getElementById(id);
            const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
            if (el) el.scrollIntoView({ behavior: reduced ? 'auto' : 'smooth', block: 'start' });
          };
          window.__setMarkdown(\(encodedInitial), true);
        </script>
        </body>
        </html>
        """
    }

    static func standaloneExportHTML(markdown: String, title: String, dark: Bool, accentHex: String) -> String {
        let escapedTitle = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return previewShellHTML(dark: dark, accentHex: accentHex, initialMarkdown: markdown)
            .replacingOccurrences(of: "<head>", with: "<head>\n<title>\(escapedTitle)</title>")
    }

    static func jsStringLiteral(_ text: String) -> String {
        if let data = try? JSONEncoder().encode(text),
           let encoded = String(data: data, encoding: .utf8) {
            return encoded
        }
        return "\"\""
    }
}

enum MarkdownViewMode: String, CaseIterable, Identifiable {
    case split
    case editor
    case preview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .split: return L("分栏")
        case .editor: return L("编辑")
        case .preview: return L("预览")
        }
    }

    var symbol: String {
        switch self {
        case .split: return "rectangle.split.2x1"
        case .editor: return "pencil"
        case .preview: return "eye"
        }
    }
}

enum MarkdownFormatAction {
    case heading(Int)
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeBlock
    case quote
    case bulletList
    case numberedList
    case taskList
    case link
    case table
    case divider
}

struct MarkdownToolboxView: View {
    @ObservedObject var model: AppModel
    let onCopySuccess: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @StoredState private var markdownText = MarkdownDocumentTools.sampleDocument
    @StoredState private var savedSnapshot = MarkdownDocumentTools.sampleDocument
    @StoredState private var currentFileURL: URL?
    @StoredState private var viewMode: MarkdownViewMode = .split
    @StoredState private var showsOutline = false
    @StoredState private var statusText: String?
    @StoredState private var statusIsError = false
    @StoredState private var pendingFormat: (id: UUID, action: MarkdownFormatAction)?
    @StoredState private var scrollToHeadingTarget: (id: UUID, anchor: String)?
    @StoredState private var exportPDFTrigger: (id: UUID, url: URL)?
    @StoredState private var isDropTargeted = false

    private var isDirty: Bool {
        markdownText != savedSnapshot
    }

    private var documentTitle: String {
        currentFileURL?.lastPathComponent ?? L("未命名文档.md")
    }

    private var headings: [MarkdownHeadingItem] {
        MarkdownDocumentTools.extractHeadings(from: markdownText)
    }

    private var docStats: MarkdownStats {
        MarkdownDocumentTools.stats(of: markdownText)
    }

    private var currentAccentHex: String {
        if model.accentColor == .custom,
           let normalized = AppAccentColor.normalizedHex(model.customAccentHex) {
            return normalized
        }
        return AppAccentColor.hexString(from: model.accentColor.lightNSColor)
    }

    private var modeOptions: [MSnipSegmentOption<MarkdownViewMode>] {
        MarkdownViewMode.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topActionBar
            Rectangle().fill(Palette.line).frame(height: 1)
            if viewMode != .preview {
                formatToolbar
                Rectangle().fill(Palette.line).frame(height: 1)
            }
            HStack(spacing: 0) {
                if showsOutline {
                    outlineSidebar
                    Rectangle().fill(Palette.line).frame(width: 1)
                }
                mainWorkspace
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            bottomStatusBar
        }
        .background(Palette.background)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Palette.accentSoft.opacity(0.45))
                    .overlay {
                        Label(L("松开以打开 Markdown 文档"), systemImage: "doc.plaintext")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Palette.panel, in: Capsule())
                    }
                    .padding(10)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .background {
            Button("") { saveDocument(saveAs: false) }
                .keyboardShortcut("s", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
    }

    private var topActionBar: some View {
        HStack(spacing: 8) {
            Button { newDocument() } label: {
                Label(L("新建"), systemImage: "doc.badge.plus")
            }
            .buttonStyle(QuietButton())

            Button { openDocument() } label: {
                Label(L("打开"), systemImage: "folder")
            }
            .buttonStyle(QuietButton())

            Button { saveDocument(saveAs: false) } label: {
                Label(L("保存"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(QuietButton())
            .help("\(L("保存")) (⌘S)")

            Button {
                showsOutline.toggle()
            } label: {
                Label(L("目录"), systemImage: "list.bullet.indent")
                    .foregroundStyle(showsOutline ? .white : Palette.ink)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(showsOutline ? Palette.accent : Palette.controlBg,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(showsOutline ? Palette.accent : Palette.line, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)

            MSnipSegmentedControl(options: modeOptions, selection: $viewMode, compact: true)

            Spacer(minLength: 6)

            Button { copyMarkdown() } label: {
                Label(L("复制"), systemImage: "doc.on.doc")
            }
            .buttonStyle(QuietButton())

            Menu {
                Button { saveDocument(saveAs: true) } label: {
                    Label(L("另存为 Markdown…"), systemImage: "doc.text")
                }
                Button { exportHTML() } label: {
                    Label(L("导出 HTML…"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Button { exportPDF() } label: {
                    Label(L("导出 PDF…"), systemImage: "doc.richtext")
                }
            } label: {
                Label(L("导出"), systemImage: "square.and.arrow.up")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Palette.barBg)
    }

    private var formatToolbar: some View {
        HorizontalWheelScrollView(showsIndicators: false) {
            HStack(spacing: 4) {
                fmtButton("H1", help: L("一级标题")) { triggerFormat(.heading(1)) }
                fmtButton("H2", help: L("二级标题")) { triggerFormat(.heading(2)) }
                fmtButton("H3", help: L("三级标题")) { triggerFormat(.heading(3)) }
                toolbarDivider
                fmtIconButton("bold", help: L("粗体")) { triggerFormat(.bold) }
                fmtIconButton("italic", help: L("斜体")) { triggerFormat(.italic) }
                fmtIconButton("strikethrough", help: L("删除线")) { triggerFormat(.strikethrough) }
                fmtIconButton("chevron.left.forwardslash.chevron.right", help: L("行内代码")) { triggerFormat(.inlineCode) }
                fmtIconButton("curlybraces.square", help: L("代码块")) { triggerFormat(.codeBlock) }
                toolbarDivider
                fmtIconButton("text.quote", help: L("引用")) { triggerFormat(.quote) }
                fmtIconButton("list.bullet", help: L("无序列表")) { triggerFormat(.bulletList) }
                fmtIconButton("list.number", help: L("有序列表")) { triggerFormat(.numberedList) }
                fmtIconButton("checklist", help: L("任务清单")) { triggerFormat(.taskList) }
                toolbarDivider
                fmtIconButton("link", help: L("链接")) { triggerFormat(.link) }
                fmtIconButton("tablecells", help: L("表格")) { triggerFormat(.table) }
                fmtIconButton("minus", help: L("分割线")) { triggerFormat(.divider) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
        }
        .background(Palette.sidebar.opacity(0.65))
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
    }

    private func fmtButton(_ text: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.secondaryInk)
                .frame(minWidth: 26, minHeight: 24, maxHeight: 24)
                .padding(.horizontal, 4)
                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).stroke(Palette.line, lineWidth: 0.75))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5.5))
        .help(help)
    }

    private func fmtIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 26, height: 24)
                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).stroke(Palette.line, lineWidth: 0.75))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5.5))
        .help(help)
    }

    private var outlineSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("大纲目录"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer()
                Text("\(headings.count)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            Rectangle().fill(Palette.line).frame(height: 1)
            if headings.isEmpty {
                Text(L("文档中暂无 # 标题"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .padding(12)
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(headings) { item in
                            Button {
                                if viewMode == .editor { viewMode = .split }
                                scrollToHeadingTarget = (UUID(), item.id)
                            } label: {
                                Text(item.title)
                                    .font(.system(size: item.level == 1 ? 12 : 11.5, weight: item.level <= 2 ? .semibold : .regular))
                                    .foregroundStyle(item.level <= 2 ? Palette.ink : Palette.secondaryInk)
                                    .lineLimit(1)
                                    .padding(.leading, CGFloat((item.level - 1) * 10))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(width: 196)
        .background(Palette.sidebar)
    }

    @ViewBuilder
    private var mainWorkspace: some View {
        switch viewMode {
        case .editor:
            MarkdownCodeEditor(
                text: $markdownText,
                pendingFormat: pendingFormat,
                onOpenDroppedFile: { loadFile($0) }
            )
        case .preview:
            MarkdownPreviewWebView(
                markdown: markdownText,
                dark: colorScheme == .dark,
                accentHex: currentAccentHex,
                scrollToHeadingTarget: scrollToHeadingTarget,
                exportPDFTrigger: exportPDFTrigger,
                onCopyCode: { code in
                    copyTextSilently(code, notice: L("已复制代码块"))
                },
                onExportPDFDone: { result in
                    switch result {
                    case .success(let url):
                        setStatus("\(L("已导出 PDF："))\(url.lastPathComponent)", isError: false)
                    case .failure(let error):
                        setStatus("\(L("导出 PDF 失败："))\(error.localizedDescription)", isError: true)
                    }
                }
            )
        case .split:
            HSplitView {
                MarkdownCodeEditor(
                    text: $markdownText,
                    pendingFormat: pendingFormat,
                    onOpenDroppedFile: { loadFile($0) }
                )
                .frame(minWidth: 260)

                MarkdownPreviewWebView(
                    markdown: markdownText,
                    dark: colorScheme == .dark,
                    accentHex: currentAccentHex,
                    scrollToHeadingTarget: scrollToHeadingTarget,
                    exportPDFTrigger: exportPDFTrigger,
                    onCopyCode: { code in
                        copyTextSilently(code, notice: L("已复制代码块"))
                    },
                    onExportPDFDone: { result in
                        switch result {
                        case .success(let url):
                            setStatus("\(L("已导出 PDF："))\(url.lastPathComponent)", isError: false)
                        case .failure(let error):
                            setStatus("\(L("导出 PDF 失败："))\(error.localizedDescription)", isError: true)
                        }
                    }
                )
                .frame(minWidth: 260)
            }
        }
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                if isDirty {
                    Circle().fill(Palette.accent).frame(width: 6, height: 6)
                }
                Text(documentTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
            }
            if let statusText {
                Text("·")
                    .foregroundStyle(Palette.muted)
                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusIsError ? Palette.danger : Palette.accent)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(docStats.lines) \(L("行")) · \(docStats.words) \(L("词")) · \(docStats.characters) \(L("字")) · ~\(docStats.readMinutes) \(L("分钟阅读"))")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(Palette.barBg)
    }

    // MARK: - Actions

    private func triggerFormat(_ action: MarkdownFormatAction) {
        pendingFormat = (UUID(), action)
    }

    private func newDocument() {
        currentFileURL = nil
        markdownText = ""
        savedSnapshot = ""
        setStatus(L("已新建空白文档"), isError: false)
    }

    private func openDocument() {
        let panel = NSOpenPanel()
        panel.title = L("打开 Markdown 文档")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md") { types.insert(md, at: 0) }
        if let markdown = UTType(filenameExtension: "markdown") { types.insert(markdown, at: 0) }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            loadFile(url)
        }
    }

    private func loadFile(_ url: URL) {
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            currentFileURL = url
            markdownText = content
            savedSnapshot = content
            setStatus("\(L("已打开："))\(url.lastPathComponent)", isError: false)
        } catch {
            setStatus("\(L("读取失败："))\(error.localizedDescription)", isError: true)
        }
    }

    private func saveDocument(saveAs: Bool) {
        if !saveAs, let url = currentFileURL {
            do {
                try markdownText.write(to: url, atomically: true, encoding: .utf8)
                savedSnapshot = markdownText
                setStatus("\(L("已保存："))\(url.lastPathComponent)", isError: false)
            } catch {
                setStatus("\(L("保存失败："))\(error.localizedDescription)", isError: true)
            }
            return
        }
        let panel = NSSavePanel()
        panel.title = L("保存 Markdown 文档")
        panel.nameFieldStringValue = currentFileURL?.lastPathComponent ?? "Untitled.md"
        if let md = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [md, .plainText]
        }
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try markdownText.write(to: url, atomically: true, encoding: .utf8)
                currentFileURL = url
                savedSnapshot = markdownText
                setStatus("\(L("已保存："))\(url.lastPathComponent)", isError: false)
            } catch {
                setStatus("\(L("保存失败："))\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func copyMarkdown() {
        copyTextSilently(markdownText, notice: L("已复制 Markdown 内容"))
    }

    private func copyTextSilently(_ text: String, notice: String) {
        guard !text.isEmpty else { return }
        do {
            try model.publishText(text)
            setStatus(notice, isError: false)
        } catch {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            setStatus(notice, isError: false)
        }
    }

    private func exportHTML() {
        let panel = NSSavePanel()
        panel.title = L("导出 HTML")
        let base = currentFileURL?.deletingPathExtension().lastPathComponent ?? "document"
        panel.nameFieldStringValue = "\(base).html"
        panel.allowedContentTypes = [.html]
        if panel.runModal() == .OK, let url = panel.url {
            let html = MarkdownDocumentTools.standaloneExportHTML(
                markdown: markdownText,
                title: base,
                dark: colorScheme == .dark,
                accentHex: currentAccentHex
            )
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                setStatus("\(L("已导出 HTML："))\(url.lastPathComponent)", isError: false)
            } catch {
                setStatus("\(L("导出失败："))\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func exportPDF() {
        if viewMode == .editor { viewMode = .split }
        let panel = NSSavePanel()
        panel.title = L("导出 PDF")
        let base = currentFileURL?.deletingPathExtension().lastPathComponent ?? "document"
        panel.nameFieldStringValue = "\(base).pdf"
        panel.allowedContentTypes = [.pdf]
        if panel.runModal() == .OK, let url = panel.url {
            exportPDFTrigger = (UUID(), url)
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let url else { return }
            let ext = url.pathExtension.lowercased()
            guard ["md", "markdown", "mdown", "txt"].contains(ext) else { return }
            Task { @MainActor in
                loadFile(url)
            }
        }
        return true
    }

    private func setStatus(_ text: String, isError: Bool) {
        statusText = text
        statusIsError = isError
    }
}

// MARK: - Native NSTextView Markdown Editor

private final class MarkdownEditorTextView: NSTextView {
    private var cursorTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func resetCursorRects() {
        discardCursorRects()
    }

    private func isPointerOverSelf(_ event: NSEvent) -> Bool {
        guard let window, window.isVisible, let contentView = window.contentView else { return false }
        let hit = contentView.hitTest(event.locationInWindow)
        guard hit === self || (hit?.isDescendant(of: self) ?? false) else { return false }
        let local = convert(event.locationInWindow, from: nil)
        return visibleRect.contains(local)
    }

    override func cursorUpdate(with event: NSEvent) {
        (isPointerOverSelf(event) ? NSCursor.iBeam : NSCursor.arrow).set()
    }

    override func mouseMoved(with event: NSEvent) {
        if isPointerOverSelf(event) {
            NSCursor.iBeam.set()
        }
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        super.mouseExited(with: event)
    }
}

private struct MarkdownCodeEditor: NSViewRepresentable {
    @Binding var text: String
    let pendingFormat: (id: UUID, action: MarkdownFormatAction)?
    let onOpenDroppedFile: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Palette.nsWindowBackground

        let textView = MarkdownEditorTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindPanel = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let clamped = NSRange(location: min(selected.location, (text as NSString).length), length: 0)
            textView.setSelectedRange(clamped)
        }
        if let pending = pendingFormat, context.coordinator.lastFormatID != pending.id {
            context.coordinator.lastFormatID = pending.id
            context.coordinator.apply(pending.action)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownCodeEditor
        weak var textView: NSTextView?
        var lastFormatID: UUID?

        init(parent: MarkdownCodeEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
        }

        func apply(_ action: MarkdownFormatAction) {
            guard let tv = textView else { return }
            let rawRange = tv.selectedRange()
            let ns = tv.string as NSString
            guard rawRange.location != NSNotFound, rawRange.location <= ns.length else { return }
            let range = NSRange(location: rawRange.location, length: min(rawRange.length, ns.length - rawRange.location))
            let selected = range.length > 0 ? ns.substring(with: range) : ""

            let replacement: String
            switch action {
            case .heading(let level):
                let prefix = String(repeating: "#", count: level) + " "
                replacement = prefix + (selected.isEmpty ? "标题" : selected)
            case .bold:
                let inner = selected.isEmpty ? "粗体文字" : selected
                replacement = "**\(inner)**"
            case .italic:
                let inner = selected.isEmpty ? "斜体文字" : selected
                replacement = "*\(inner)*"
            case .strikethrough:
                let inner = selected.isEmpty ? "删除线文字" : selected
                replacement = "~~\(inner)~~"
            case .inlineCode:
                let inner = selected.isEmpty ? "code" : selected
                replacement = "`\(inner)`"
            case .codeBlock:
                let inner = selected.isEmpty ? "// code" : selected
                replacement = "\n```swift\n\(inner)\n```\n"
            case .quote:
                let inner = selected.isEmpty ? "引用内容" : selected
                replacement = "> \(inner)"
            case .bulletList:
                let inner = selected.isEmpty ? "列表项" : selected
                replacement = "- \(inner)"
            case .numberedList:
                let inner = selected.isEmpty ? "列表项" : selected
                replacement = "1. \(inner)"
            case .taskList:
                let inner = selected.isEmpty ? "待办事项" : selected
                replacement = "- [ ] \(inner)"
            case .link:
                let inner = selected.isEmpty ? "链接文字" : selected
                replacement = "[\(inner)](https://example.com)"
            case .table:
                replacement = "\n| 列 1 | 列 2 | 列 3 |\n| --- | --- | --- |\n| 内容 | 内容 | 内容 |\n"
            case .divider:
                replacement = "\n---\n"
            }

            let cursorOffset = (replacement as NSString).length
            if tv.shouldChangeText(in: range, replacementString: replacement) {
                tv.replaceCharacters(in: range, with: replacement)
                tv.didChangeText()
                let nextLoc = min((tv.string as NSString).length, range.location + cursorOffset)
                tv.setSelectedRange(NSRange(location: nextLoc, length: 0))
                tv.window?.makeFirstResponder(tv)
            }
        }
    }
}

// MARK: - Live Rendered WKWebView Preview

private struct MarkdownPreviewWebView: NSViewRepresentable {
    let markdown: String
    let dark: Bool
    let accentHex: String
    let scrollToHeadingTarget: (id: UUID, anchor: String)?
    let exportPDFTrigger: (id: UUID, url: URL)?
    let onCopyCode: (String) -> Void
    let onExportPDFDone: (Result<URL, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCopyCode: onCopyCode, onExportPDFDone: onExportPDFDone)
    }

    func makeNSView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "mdBridge")
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        context.coordinator.lastMarkdown = markdown
        context.coordinator.lastDark = dark
        context.coordinator.lastAccentHex = accentHex
        let html = MarkdownDocumentTools.previewShellHTML(dark: dark, accentHex: accentHex, initialMarkdown: markdown)
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onCopyCode = onCopyCode
        context.coordinator.onExportPDFDone = onExportPDFDone
        if context.coordinator.lastDark != dark || context.coordinator.lastAccentHex != accentHex {
            context.coordinator.lastDark = dark
            context.coordinator.lastAccentHex = accentHex
            if context.coordinator.isLoaded {
                let safeAccent = accentHex.replacingOccurrences(of: "\"", with: "")
                webView.evaluateJavaScript("window.__setTheme && window.__setTheme(\(dark ? "true" : "false"), \"\(safeAccent)\");")
            }
        }
        if context.coordinator.lastMarkdown != markdown {
            context.coordinator.scheduleMarkdownUpdate(markdown, in: webView)
        }
        if let target = scrollToHeadingTarget, context.coordinator.lastScrollID != target.id {
            context.coordinator.lastScrollID = target.id
            context.coordinator.scrollToAnchor(target.anchor, in: webView)
        }
        if let trigger = exportPDFTrigger, context.coordinator.lastExportID != trigger.id {
            context.coordinator.lastExportID = trigger.id
            context.coordinator.requestPDFExport(to: trigger.url, in: webView)
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.markdownUpdateTask?.cancel()
        coordinator.markdownUpdateTask = nil
        coordinator.pendingExportURL = nil
        coordinator.pendingScrollAnchor = nil
        nsView.stopLoading()
        nsView.configuration.userContentController.removeAllUserScripts()
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "mdBridge")
        nsView.navigationDelegate = nil
        nsView.loadHTMLString("", baseURL: nil)
        coordinator.webView = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var webView: WKWebView?
        var isLoaded = false
        var lastMarkdown = ""
        var pendingMarkdown: String?
        var markdownUpdateTask: Task<Void, Never>?
        var pendingScrollAnchor: String?
        var pendingExportURL: URL?
        var lastDark = false
        var lastAccentHex = ""
        var lastScrollID: UUID?
        var lastExportID: UUID?
        var onCopyCode: (String) -> Void
        var onExportPDFDone: (Result<URL, Error>) -> Void

        init(onCopyCode: @escaping (String) -> Void, onExportPDFDone: @escaping (Result<URL, Error>) -> Void) {
            self.onCopyCode = onCopyCode
            self.onExportPDFDone = onExportPDFDone
        }

        func scheduleMarkdownUpdate(_ markdown: String, in webView: WKWebView) {
            lastMarkdown = markdown
            pendingMarkdown = markdown
            markdownUpdateTask?.cancel()
            guard isLoaded else { return }
            markdownUpdateTask = Task { @MainActor [weak self, weak webView] in
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                guard let self, let webView, self.isLoaded, let next = self.pendingMarkdown else { return }
                self.pendingMarkdown = nil
                let lit = MarkdownDocumentTools.jsStringLiteral(next)
                _ = try? await webView.evaluateJavaScript("window.__setMarkdown && window.__setMarkdown(\(lit));")
            }
        }

        func scrollToAnchor(_ anchor: String, in webView: WKWebView) {
            let safeAnchor = anchor.replacingOccurrences(of: "'", with: "")
            guard isLoaded else {
                pendingScrollAnchor = safeAnchor
                return
            }
            webView.evaluateJavaScript("window.__scrollToHeading && window.__scrollToHeading('\(safeAnchor)');")
        }

        func requestPDFExport(to targetURL: URL, in webView: WKWebView) {
            guard isLoaded else {
                pendingExportURL = targetURL
                return
            }
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView else { return }
                self.markdownUpdateTask?.cancel()
                self.markdownUpdateTask = nil
                if let next = self.pendingMarkdown {
                    self.pendingMarkdown = nil
                    let lit = MarkdownDocumentTools.jsStringLiteral(next)
                    _ = try? await webView.evaluateJavaScript("window.__setMarkdown && window.__setMarkdown(\(lit), true);")
                }
                // Let WebKit finish painting the flushed DOM before capturing PDF.
                try? await Task.sleep(for: .milliseconds(50))
                let config = WKPDFConfiguration()
                webView.createPDF(configuration: config) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let data):
                        do {
                            try data.write(to: targetURL, options: .atomic)
                            self.onExportPDFDone(.success(targetURL))
                        } catch {
                            self.onExportPDFDone(.failure(error))
                        }
                    case .failure(let error):
                        self.onExportPDFDone(.failure(error))
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            let safeAccent = lastAccentHex.replacingOccurrences(of: "\"", with: "")
            webView.evaluateJavaScript("window.__setTheme && window.__setTheme(\(lastDark ? "true" : "false"), \"\(safeAccent)\");")
            if let next = pendingMarkdown {
                pendingMarkdown = nil
                let lit = MarkdownDocumentTools.jsStringLiteral(next)
                webView.evaluateJavaScript("window.__setMarkdown && window.__setMarkdown(\(lit), true);")
            }
            if let anchor = pendingScrollAnchor {
                pendingScrollAnchor = nil
                webView.evaluateJavaScript("window.__scrollToHeading && window.__scrollToHeading('\(anchor)');")
            }
            if let exportURL = pendingExportURL {
                pendingExportURL = nil
                requestPDFExport(to: exportURL, in: webView)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https" || scheme == "mailto"),
               navigationAction.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  body["action"] as? String == "copyCode",
                  let text = body["text"] as? String else { return }
            onCopyCode(text)
        }
    }
}
