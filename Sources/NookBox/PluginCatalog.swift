import Foundation

/// Curated built-in NookBox plugin store catalog. Every plugin is a complete,
/// offline-ready mini-app with dark/light adaptive styling and full `window.nookbox`
/// bridge support (clipboard, persistent storage, toast notifications, theme sync).
enum PluginCatalog {
    static let items: [PluginCatalogItem] = [
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.regex-lab",
                name: "正则实验室",
                nameEn: "Regex Lab",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "实时正则匹配高亮、捕获组明细、替换预览与常用正则速查模板",
                descriptionEn: "Live regex match highlighting, capture group table, replacement preview, and preset patterns",
                symbol: "text.magnifyingglass",
                accentHex: "#2563EB",
                keywords: ["regex", "regexp", "正则", "正则表达式", "匹配", "zz"],
                entry: "index.html",
                windowWidth: 820,
                windowHeight: 600
            ),
            htmlProvider: { regexLabHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.cron-studio",
                name: "Cron 表达式解析器",
                nameEn: "Cron Studio",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "可视化生成 5 段式 Cron 表达式，实时解释执行周期并预览未来 10 次触发时间",
                descriptionEn: "Visual 5-field Cron builder with human-readable schedule summary and next 10 run timestamps",
                symbol: "clock.badge.checkmark",
                accentHex: "#0891B2",
                keywords: ["cron", "crontab", "定时", "任务", "计划任务", "ds"],
                entry: "index.html",
                windowWidth: 780,
                windowHeight: 580
            ),
            htmlProvider: { cronStudioHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.jwt-inspector",
                name: "JWT 令牌解析器",
                nameEn: "JWT Inspector",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "本地离线解码 JWT Header 与 Payload，自动校验 exp/iat 过期倒计时并一键复制",
                descriptionEn: "Offline JWT Header & Payload decoder with automatic exp/iat countdown and one-click JSON copy",
                symbol: "key.horizontal",
                accentHex: "#7C3AED",
                keywords: ["jwt", "token", "auth", "令牌", "解码", "鉴权"],
                entry: "index.html",
                windowWidth: 780,
                windowHeight: 560
            ),
            htmlProvider: { jwtInspectorHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.focus-timer",
                name: "番茄专注钟",
                nameEn: "Focus Timer",
                version: "1.0.0",
                author: "Trove",
                category: .productivity,
                description: "极简番茄钟、自定义倒计时与今日专注记录，数据自动保存在本机",
                descriptionEn: "Minimal Pomodoro timer, custom countdown, and persistent daily focus session counter",
                symbol: "timer",
                accentHex: "#E11D48",
                keywords: ["pomodoro", "timer", "focus", "番茄", "番茄钟", "倒计时", "专注", "fqz"],
                entry: "index.html",
                windowWidth: 540,
                windowHeight: 520,
                minWidth: 420,
                minHeight: 420
            ),
            htmlProvider: { focusTimerHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.sticky-notes",
                name: "便签草稿本",
                nameEn: "Sticky Notes",
                version: "1.0.0",
                author: "Trove",
                category: .text,
                description: "多标签随手记与字数统计，支持搜索筛选、实时自动持久化与一键复制",
                descriptionEn: "Multi-note scratchpad with instant search, word count, persistent auto-save, and one-click copy",
                symbol: "note.text",
                accentHex: "#D97706",
                keywords: ["note", "notes", "memo", "scratchpad", "便签", "草稿", "笔记", "bq"],
                entry: "index.html",
                windowWidth: 780,
                windowHeight: 540
            ),
            htmlProvider: { stickyNotesHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.unit-converter",
                name: "单位与进制换算",
                nameEn: "Unit & Base Converter",
                version: "1.0.0",
                author: "Trove",
                category: .utilities,
                description: "二/八/十/十六进制实时互转，外加存储容量、CSS px/rem 与温度单位换算",
                descriptionEn: "Live Binary/Octal/Decimal/Hex base converter plus storage size, CSS px/rem, and temperature",
                symbol: "arrow.left.arrow.right.square",
                accentHex: "#059669",
                keywords: ["unit", "base", "hex", "bin", "px", "rem", "单位", "进制", "换算", "jz"],
                entry: "index.html",
                windowWidth: 740,
                windowHeight: 540
            ),
            htmlProvider: { unitConverterHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.svg-studio",
                name: "SVG 预览与优化",
                nameEn: "SVG Studio",
                version: "1.0.0",
                author: "Trove",
                category: .design,
                description: "实时预览 SVG 矢量图（棋盘格/深浅底切换）、压缩体积并导出 Data URI / CSS",
                descriptionEn: "Live SVG preview with checkerboard/light/dark backgrounds, minification, and Data URI export",
                symbol: "scribble.variable",
                accentHex: "#EA580C",
                keywords: ["svg", "icon", "vector", "datauri", "矢量", "图标", "优化"],
                entry: "index.html",
                windowWidth: 840,
                windowHeight: 580
            ),
            htmlProvider: { svgStudioHTML }
        ),
        PluginCatalogItem(
            manifest: PluginManifest(
                id: "dev.nookbox.plugin.world-clock",
                name: "世界时钟与时区",
                nameEn: "World Clock & Timezone",
                version: "1.0.0",
                author: "Trove",
                category: .productivity,
                description: "多城市实时时钟与跨时区会议时间滑块，一眼换算北京/东京/伦敦/纽约/硅谷时间",
                descriptionEn: "Live multi-city clocks and an interactive timezone meeting slider across global cities",
                symbol: "globe.asia.australia",
                accentHex: "#0284C7",
                keywords: ["clock", "timezone", "tz", "utc", "世界时钟", "时区", "会议时间", "sq"],
                entry: "index.html",
                windowWidth: 760,
                windowHeight: 540
            ),
            htmlProvider: { worldClockHTML }
        )
    ]

    // MARK: - Shared Base CSS & Theme Script

    private static let sharedShellHead = """
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width,initial-scale=1" />
    <meta name="color-scheme" content="light dark" />
    <style>
      :root {
        color-scheme: light;
        --bg: #f3f5f9; --panel: #ffffff; --control: #f8fafd; --input: #f4f6fa;
        --ink: #141923; --secondary: #515b6d; --muted: #798395;
        --line: rgba(15,25,46,0.10); --accent: #2563eb;
        --accent-soft: color-mix(in srgb, var(--accent) 15%, transparent);
        --success: #0d9468; --danger: #dc2626; --warn: #d97706;
        --scrollbar-thumb: #798395; --scrollbar-track: transparent;
        accent-color: var(--accent);
      }
      :root.dark {
        color-scheme: dark;
        --bg: #111317; --panel: #1b1f26; --control: #252a34; --input: #13161b;
        --ink: #f2f5fa; --secondary: #9fabb8; --muted: #748094;
        --line: rgba(255,255,255,0.09); --accent: #3b82f6;
        --accent-soft: color-mix(in srgb, var(--accent) 22%, transparent);
        --success: #34d399; --danger: #f87171; --warn: #fbbf24;
        --scrollbar-thumb: #8b96a8; --scrollbar-track: transparent;
      }
      * { box-sizing: border-box; }
      ::selection { background: var(--accent-soft); color: inherit; }
      html, textarea, pre, .match-list, .note-list {
        scrollbar-width: thin;
        scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
      }
      @supports not (scrollbar-color: auto) {
        html, textarea, pre, .match-list, .note-list { scrollbar-width: auto; }
        html::-webkit-scrollbar, textarea::-webkit-scrollbar, pre::-webkit-scrollbar,
        .match-list::-webkit-scrollbar, .note-list::-webkit-scrollbar { width: 8px; height: 8px; }
        html::-webkit-scrollbar-thumb, textarea::-webkit-scrollbar-thumb, pre::-webkit-scrollbar-thumb,
        .match-list::-webkit-scrollbar-thumb, .note-list::-webkit-scrollbar-thumb {
          background: var(--scrollbar-thumb); border-radius: 999px;
        }
        html::-webkit-scrollbar-track, textarea::-webkit-scrollbar-track, pre::-webkit-scrollbar-track,
        .match-list::-webkit-scrollbar-track, .note-list::-webkit-scrollbar-track {
          background: var(--scrollbar-track);
        }
      }
      html, body { margin: 0; padding: 0; height: 100%; background: var(--bg); color: var(--ink);
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
        font-size: 13px; -webkit-font-smoothing: antialiased; }
      .wrap { padding: 16px; display: flex; flex-direction: column; gap: 12px; min-height: 100%;
        container-type: inline-size; container-name: plugin; }
      .card { background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 14px; contain: layout style; }
      .row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
      .grid2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
      input, textarea, select {
        width: 100%; background: var(--input); color: var(--ink); border: 1px solid var(--line);
        border-radius: 8px; padding: 8px 10px; font-size: 12.5px;
        font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      }
      textarea { resize: vertical; }
      input:focus, textarea:focus, select:focus { border-color: var(--accent); }
      :where(a, button, input, textarea, select, [tabindex]):focus-visible {
        outline: 2px solid var(--accent); outline-offset: 2px;
      }
      button {
        border: 1px solid var(--line); background: var(--control); color: var(--ink);
        border-radius: 8px; padding: 6px 12px; min-block-size: 28px; font-size: 12px; font-weight: 600; cursor: pointer;
        transition: opacity .15s ease-out, background .15s ease-out, border-color .15s ease-out;
      }
      button:hover { opacity: 0.9; border-color: color-mix(in srgb, var(--accent) 40%, var(--line)); }
      @media (prefers-reduced-motion: no-preference) {
        button { transition: opacity .15s ease-out, background .15s ease-out, border-color .15s ease-out, scale .12s ease-out; }
        button:active { scale: 0.97; }
      }
      button.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
      button.chip { padding: 4px 10px; min-block-size: 26px; border-radius: 999px; font-size: 11px; font-weight: 500; }
      button.chip.active { background: var(--accent); border-color: var(--accent); color: #fff; }
      .cap { display: block; font-size: 11px; font-weight: 600; color: var(--secondary); margin-bottom: 5px; }
      .mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
      .muted { color: var(--muted); font-size: 11.5px; }
      .badge { display: inline-flex; align-items: center; padding: 2px 8px; border-radius: 999px;
        font-size: 11px; font-weight: 600; background: var(--accent-soft); color: var(--accent); }
      pre { margin: 0; white-space: pre-wrap; word-break: break-all; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
      @container plugin (width < 560px) {
        .grid2 { grid-template-columns: 1fr; }
      }
    </style>
    <script>
      function applyNookTheme(t) {
        if (!t) return;
        document.documentElement.classList.toggle('dark', !!t.dark);
        if (t.accentHex) {
          document.documentElement.style.setProperty('--accent', t.accentHex);
        }
        if (t.language) {
          document.documentElement.lang = t.language;
        }
      }
      window.addEventListener('nookbox-theme-change', (e) => applyNookTheme(e.detail));
      document.addEventListener('DOMContentLoaded', () => {
        if (window.nookbox && window.nookbox.getTheme) applyNookTheme(window.nookbox.getTheme());
      });
      function nbCopy(text, label) {
        if (!text) return;
        if (window.nookbox && window.nookbox.copyText) {
          window.nookbox.copyText(String(text));
        } else if (navigator.clipboard) {
          navigator.clipboard.writeText(String(text));
        }
        if (label && window.nookbox && window.nookbox.notify) window.nookbox.notify(label);
      }
    </script>
    """

    static func starterTemplateHTML(title: String) -> String {
        let escapedTitle = title
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        \(sharedShellHead)
        <title>\(escapedTitle)</title>
        </head>
        <body>
          <main class="wrap">
            <div class="card">
              <div class="row" style="justify-content:space-between;margin-bottom:8px;">
                <strong>\(escapedTitle)</strong>
                <span class="badge">Trove Plugin</span>
              </div>
              <p class="muted" style="margin:0 0 12px;">
                这是一个可自由编辑的示例插件。点击窗口右上角「在访达中显示」即可修改 <code>index.html</code> 与 <code>plugin.json</code>，改完后按 ⌘R 立即重载。
              </p>
              <label class="cap" for="memo">持久化备忘（自动通过 window.nookbox.setStorage 保存）</label>
              <textarea id="memo" rows="6" placeholder="在这里输入内容，下次打开插件窗口会自动恢复…"></textarea>
              <div class="row" style="margin-top:10px;">
                <button type="button" class="primary" onclick="nbCopy(document.getElementById('memo').value, '已复制内容')">复制内容</button>
                <button type="button" onclick="readClip()">从剪贴板粘贴</button>
              </div>
            </div>
          </main>
          <script>
            const memo = document.getElementById('memo');
            (async () => {
              if (window.nookbox?.getStorage) {
                const saved = await window.nookbox.getStorage('memo');
                if (saved) memo.value = saved;
              }
            })();
            memo.addEventListener('input', () => window.nookbox?.setStorage('memo', memo.value));
            async function readClip() {
              if (!window.nookbox?.readClipboard) return;
              const txt = await window.nookbox.readClipboard();
              if (txt) { memo.value = txt; window.nookbox.setStorage('memo', txt); }
            }
          </script>
        </body>
        </html>
        """
    }

    // MARK: - 1. Regex Lab
    private static let regexLabHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>正则实验室 · Regex Lab</title>\(sharedShellHead)
    <style>
      .hl-box { background: var(--input); border: 1px solid var(--line); border-radius: 8px; padding: 10px;
        min-height: 96px; white-space: pre-wrap; word-break: break-word; line-height: 1.65;
        font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12.5px; }
      mark { background: var(--accent-soft); color: inherit; border-radius: 3px; padding: 0 2px; border-bottom: 2px solid var(--accent); }
      .match-list { max-height: 160px; overflow: auto; display: flex; flex-direction: column; gap: 6px; contain: layout style; }
      .match-item { padding: 7px 10px; border-radius: 8px; background: var(--input); border: 1px solid var(--line); font-size: 12px; }
      .match-item:nth-child(n + 8) { content-visibility: auto; contain-intrinsic-size: auto none auto 34px; }
      .err { color: var(--danger); font-size: 12px; margin-top: 6px; }
    </style>
    </head><body>
    <main class="wrap">
      <div class="card">
        <div class="row" style="margin-bottom:8px;">
          <div style="flex:1;min-width:180px;"><label class="cap" for="pat">正则表达式 / Pattern</label><input id="pat" value="([a-zA-Z0-9._%+-]+)@([a-zA-Z0-9.-]+\\.[a-zA-Z]{2,})" /></div>
          <div style="width:92px;"><label class="cap" for="flags">Flags</label><input id="flags" value="g" /></div>
          <div style="align-self:flex-end;"><button type="button" class="primary" onclick="nbCopy('/'+pat.value+'/'+flags.value, '已复制正则')">复制正则</button></div>
        </div>
        <div class="row" id="presets"></div>
        <div id="err" class="err" role="alert"></div>
      </div>
      <div class="grid2" style="flex:1;">
        <div class="card" style="display:flex;flex-direction:column;gap:8px;">
          <label class="cap" for="src">测试文本 / Test String</label>
          <textarea id="src" style="flex:1;min-height:140px;">联系邮箱: hello@nookbox.dev 或 support@example.com
    日期: 2026-12-25  IP: 192.168.1.100  手机: 13800138000</textarea>
          <label class="cap" for="rep">替换模板 / Replace With</label>
          <input id="rep" placeholder="例如: $1 [at] $2" value="$1 [at] $2" />
        </div>
        <div class="card" style="display:flex;flex-direction:column;gap:8px;">
          <div class="row" style="justify-content:space-between;"><span class="cap" style="margin:0;">匹配高亮</span><span class="badge" id="count" aria-live="polite">0 处匹配</span></div>
          <div id="hl" class="hl-box"></div>
          <div class="row" style="justify-content:space-between;"><span class="cap" style="margin:0;">替换结果</span><button type="button" class="chip" onclick="nbCopy(repOut.textContent, '已复制替换结果')">复制</button></div>
          <div id="repOut" class="hl-box" style="min-height:54px;"></div>
        </div>
      </div>
      <div class="card">
        <span class="cap">捕获组明细 / Matches & Groups</span>
        <div id="list" class="match-list"></div>
      </div>
    </main>
    <script>
      const PRESETS = [
        ['邮箱', '([a-zA-Z0-9._%+-]+)@([a-zA-Z0-9.-]+\\\\.[a-zA-Z]{2,})', 'g'],
        ['手机号', '1[3-9]\\\\d{9}', 'g'],
        ['IPv4', '\\\\b(?:\\\\d{1,3}\\\\.){3}\\\\d{1,3}\\\\b', 'g'],
        ['URL', 'https?://[^\\\\s]+', 'g'],
        ['日期', '(\\\\d{4})-(\\\\d{2})-(\\\\d{2})', 'g'],
        ['中文', '[\\\\u4e00-\\\\u9fa5]+', 'g']
      ];
      const presetsEl = document.getElementById('presets');
      PRESETS.forEach(([label, p, f]) => {
        const b = document.createElement('button');
        b.className = 'chip'; b.textContent = label;
        b.onclick = () => { pat.value = p; flags.value = f; run(); };
        presetsEl.appendChild(b);
      });
      const pat = document.getElementById('pat'), flags = document.getElementById('flags');
      const src = document.getElementById('src'), rep = document.getElementById('rep');
      const hl = document.getElementById('hl'), repOut = document.getElementById('repOut');
      const list = document.getElementById('list'), err = document.getElementById('err'), count = document.getElementById('count');
      function esc(s) { return s.replace(/[&<>]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;'}[c])); }
      function run() {
        err.textContent = ''; list.innerHTML = '';
        if (!pat.value) { hl.textContent = src.value; repOut.textContent = src.value; count.textContent = '0 处匹配'; return; }
        let re;
        try { re = new RegExp(pat.value, flags.value); } catch (e) { err.textContent = e.message; return; }
        const text = src.value;
        const gFlags = flags.value.includes('g') ? flags.value : flags.value + 'g';
        const iter = new RegExp(pat.value, gFlags);
        let out = '', last = 0, matches = [], m;
        while ((m = iter.exec(text)) !== null) {
          matches.push(m);
          out += esc(text.slice(last, m.index)) + '<mark>' + esc(m[0]) + '</mark>';
          last = m.index + m[0].length;
          if (m[0].length === 0) iter.lastIndex++;
          if (!flags.value.includes('g') || matches.length >= 200) break;
        }
        out += esc(text.slice(last));
        hl.innerHTML = out;
        count.textContent = matches.length + ' 处匹配';
        try { repOut.textContent = text.replace(re, rep.value); } catch { repOut.textContent = text; }
        const frag = document.createDocumentFragment();
        matches.forEach((m, i) => {
          const div = document.createElement('div'); div.className = 'match-item mono';
          const groups = m.slice(1).map((g, gi) => '$' + (gi + 1) + '=' + JSON.stringify(g)).join('  ');
          div.textContent = '#' + (i + 1) + ' @' + m.index + ': ' + JSON.stringify(m[0]) + (groups ? '  →  ' + groups : '');
          frag.appendChild(div);
        });
        list.replaceChildren(frag);
      }
      let rafId = 0;
      function scheduleRun() {
        if (rafId) return;
        rafId = requestAnimationFrame(() => { rafId = 0; run(); });
      }
      [pat, flags, src, rep].forEach(el => el.addEventListener('input', scheduleRun));
      run();
    </script>
    </body></html>
    """

    // MARK: - 2. Cron Studio
    private static let cronStudioHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>Cron 表达式解析器 · Cron Studio</title>\(sharedShellHead)
    <style>
      .fields { display: grid; grid-template-columns: repeat(5, 1fr); gap: 8px; }
      .runs { display: grid; grid-template-columns: 1fr 1fr; gap: 6px; margin-top: 8px; }
      .run-item { background: var(--input); border: 1px solid var(--line); border-radius: 8px; padding: 7px 10px; font-size: 12px; }
      @container plugin (width < 520px) {
        .fields { grid-template-columns: repeat(auto-fit, minmax(92px, 1fr)); }
        .runs { grid-template-columns: 1fr; }
      }
    </style>
    </head><body>
    <main class="wrap">
      <div class="card">
        <div class="row" style="justify-content:space-between;margin-bottom:8px;">
          <label class="cap" for="expr" style="margin:0;">5 段式 Cron 表达式（分 时 日 月 周）</label>
          <button type="button" class="primary" onclick="nbCopy(expr.value, '已复制 Cron 表达式')">复制表达式</button>
        </div>
        <input id="expr" value="*/15 9-18 * * 1-5" style="font-size:16px;font-weight:700;text-align:center;letter-spacing:1px;" />
        <div class="row" id="presets" style="margin-top:10px;"></div>
      </div>
      <div class="card">
        <div class="fields">
          <div><label class="cap" for="f0">分钟 (0-59)</label><input id="f0" /></div>
          <div><label class="cap" for="f1">小时 (0-23)</label><input id="f1" /></div>
          <div><label class="cap" for="f2">日期 (1-31)</label><input id="f2" /></div>
          <div><label class="cap" for="f3">月份 (1-12)</label><input id="f3" /></div>
          <div><label class="cap" for="f4">星期 (0-6)</label><input id="f4" /></div>
        </div>
        <div id="summary" aria-live="polite" style="margin-top:12px;font-size:13.5px;font-weight:600;color:var(--accent);"></div>
      </div>
      <div class="card" style="flex:1;">
        <span class="cap">未来 10 次触发时间 / Next 10 Runs</span>
        <div id="runs" class="runs mono"></div>
      </div>
    </main>
    <script>
      const PRESETS = [
        ['每分钟', '* * * * *'], ['每5分钟', '*/5 * * * *'], ['工作日每15分', '*/15 9-18 * * 1-5'],
        ['每天凌晨2点', '0 2 * * *'], ['每周一9点', '0 9 * * 1'], ['每月1号0点', '0 0 1 * *']
      ];
      const expr = document.getElementById('expr');
      const fs = [0,1,2,3,4].map(i => document.getElementById('f'+i));
      const presets = document.getElementById('presets'), summary = document.getElementById('summary'), runs = document.getElementById('runs');
      PRESETS.forEach(([l, v]) => {
        const b = document.createElement('button'); b.className = 'chip'; b.textContent = l;
        b.onclick = () => { expr.value = v; syncFromExpr(); };
        presets.appendChild(b);
      });
      function parseField(str, min, max) {
        const set = new Set();
        for (const part of str.split(',')) {
          const [range, stepStr] = part.trim().split('/');
          const step = stepStr ? parseInt(stepStr, 10) : 1;
          if (!step || step < 1) return null;
          let start = min, end = max;
          if (range !== '*') {
            if (range.includes('-')) {
              const [a, b] = range.split('-').map(Number);
              if (Number.isNaN(a) || Number.isNaN(b)) return null;
              start = a; end = b;
            } else {
              const a = Number(range);
              if (Number.isNaN(a)) return null;
              start = a; end = stepStr ? max : a;
            }
          }
          if (start < min || end > max || start > end) return null;
          for (let v = start; v <= end; v += step) set.add(v);
        }
        return set.size ? set : null;
      }
      function render(parts) {
        if (parts.length !== 5) { summary.textContent = '请输入 5 段由空格分隔的字段'; runs.innerHTML = ''; return; }
        const mins = parseField(parts[0], 0, 59), hrs = parseField(parts[1], 0, 23),
              dom = parseField(parts[2], 1, 31), mon = parseField(parts[3], 1, 12),
              dowRaw = parseField(parts[4], 0, 7);
        const dow = dowRaw ? new Set([...dowRaw].map(v => v === 7 ? 0 : v)) : null;
        if (!mins || !hrs || !dom || !mon || !dow) { summary.textContent = '表达式包含无效数值或范围'; runs.innerHTML = ''; return; }
        summary.textContent = `分钟 [${parts[0]}] · 小时 [${parts[1]}] · 日期 [${parts[2]}] · 月份 [${parts[3]}] · 星期 [${parts[4]}]`;
        const results = [];
        const d = new Date(); d.setSeconds(0, 0); d.setMinutes(d.getMinutes() + 1);
        let guard = 0;
        while (results.length < 10 && guard < 200000) {
          guard++;
          if (!mon.has(d.getMonth() + 1)) { d.setMonth(d.getMonth() + 1, 1); d.setHours(0, 0, 0, 0); continue; }
          if (!dom.has(d.getDate()) || !dow.has(d.getDay())) { d.setDate(d.getDate() + 1); d.setHours(0, 0, 0, 0); continue; }
          if (!hrs.has(d.getHours())) { d.setHours(d.getHours() + 1, 0, 0, 0); continue; }
          if (!mins.has(d.getMinutes())) { d.setMinutes(d.getMinutes() + 1); continue; }
          results.push(new Date(d));
          d.setMinutes(d.getMinutes() + 1);
        }
        const pad = n => String(n).padStart(2, '0');
        const wk = ['日','一','二','三','四','五','六'];
        runs.innerHTML = results.map((t, i) =>
          `<div class="run-item">#${i+1} &nbsp; ${t.getFullYear()}-${pad(t.getMonth()+1)}-${pad(t.getDate())} ${pad(t.getHours())}:${pad(t.getMinutes())} (周${wk[t.getDay()]})</div>`
        ).join('') || '<div class="muted">近期内无匹配执行时间</div>';
      }
      function syncFromExpr() {
        const parts = expr.value.trim().split(/\\s+/);
        fs.forEach((f, i) => f.value = parts[i] ?? '');
        render(parts);
      }
      function syncFromFields() {
        const parts = fs.map(f => f.value.trim() || '*');
        expr.value = parts.join(' ');
        render(parts);
      }
      expr.addEventListener('input', syncFromExpr);
      fs.forEach(f => f.addEventListener('input', syncFromFields));
      syncFromExpr();
    </script>
    </body></html>
    """

    // MARK: - 3. JWT Inspector
    private static let jwtInspectorHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>JWT 令牌解析器 · JWT Inspector</title>\(sharedShellHead)</head><body>
    <main class="wrap">
      <div class="card">
        <div class="row" style="justify-content:space-between;margin-bottom:6px;">
          <label class="cap" for="jwt" style="margin:0;">JWT Token</label>
          <div class="row">
            <button type="button" class="chip" onclick="pasteClip()">从剪贴板读取</button>
            <button type="button" class="chip" onclick="loadSample()">示例 Token</button>
          </div>
        </div>
        <textarea id="jwt" rows="4" placeholder="粘贴 eyJhbGciOiJIUzI1NiIs..."></textarea>
        <div id="status" class="row" aria-live="polite" style="margin-top:8px;"></div>
      </div>
      <div class="grid2" style="flex:1;">
        <div class="card" style="display:flex;flex-direction:column;gap:8px;">
          <div class="row" style="justify-content:space-between;">
            <span class="cap" style="margin:0;">Header</span>
            <button type="button" class="chip" onclick="nbCopy(hdr.textContent, '已复制 Header')">复制 JSON</button>
          </div>
          <pre id="hdr" style="flex:1;background:var(--input);padding:10px;border-radius:8px;border:1px solid var(--line);"></pre>
        </div>
        <div class="card" style="display:flex;flex-direction:column;gap:8px;">
          <div class="row" style="justify-content:space-between;">
            <span class="cap" style="margin:0;">Payload</span>
            <button type="button" class="chip" onclick="nbCopy(pay.textContent, '已复制 Payload')">复制 JSON</button>
          </div>
          <pre id="pay" style="flex:1;background:var(--input);padding:10px;border-radius:8px;border:1px solid var(--line);"></pre>
        </div>
      </div>
    </main>
    <script>
      const jwt = document.getElementById('jwt'), hdr = document.getElementById('hdr'),
            pay = document.getElementById('pay'), statusEl = document.getElementById('status');
      function b64urlDecode(str) {
        const s = str.replace(/-/g, '+').replace(/_/g, '/');
        const pad = s.length % 4 ? '='.repeat(4 - s.length % 4) : '';
        const bin = atob(s + pad);
        const bytes = Uint8Array.from(bin, c => c.charCodeAt(0));
        return new TextDecoder().decode(bytes);
      }
      function loadSample() {
        const now = Math.floor(Date.now() / 1000);
        const enc = o => btoa(JSON.stringify(o)).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'');
        jwt.value = enc({alg:'HS256',typ:'JWT'}) + '.' + enc({sub:'u_1024',name:'Trove User',role:'admin',iat:now,exp:now+3600}) + '.signature_placeholder';
        decode();
      }
      async function pasteClip() {
        if (window.nookbox?.readClipboard) {
          const t = await window.nookbox.readClipboard();
          if (t) { jwt.value = t.trim(); decode(); }
        }
      }
      function makeSpan(text, cls, styles) {
        const el = document.createElement('span');
        if (cls) el.className = cls;
        if (styles) Object.assign(el.style, styles);
        el.textContent = text;
        return el;
      }
      function decode() {
        statusEl.replaceChildren(); hdr.textContent = ''; pay.textContent = '';
        const parts = jwt.value.trim().split('.');
        if (parts.length < 2) { statusEl.appendChild(makeSpan('请输入标准三段式 JWT', 'muted')); return; }
        try {
          const h = JSON.parse(b64urlDecode(parts[0]));
          const p = JSON.parse(b64urlDecode(parts[1]));
          hdr.textContent = JSON.stringify(h, null, 2);
          pay.textContent = JSON.stringify(p, null, 2);
          if (h.alg) statusEl.appendChild(makeSpan('ALG: ' + String(h.alg), 'badge'));
          if (typeof p.exp === 'number') {
            const diff = p.exp - Math.floor(Date.now() / 1000);
            const dt = new Date(p.exp * 1000).toLocaleString();
            const color = diff > 0 ? 'var(--success)' : 'var(--danger)';
            const label = diff > 0 ? `有效 · 剩余 ${Math.floor(diff/60)} 分钟 (${dt})` : `已过期 (${dt})`;
            statusEl.appendChild(makeSpan(label, 'badge', { color, background: 'transparent', border: `1px solid ${color}` }));
          }
          if (typeof p.iat === 'number') {
            statusEl.appendChild(makeSpan(`签发: ${new Date(p.iat * 1000).toLocaleString()}`, 'muted'));
          }
        } catch (e) {
          statusEl.appendChild(makeSpan(`解析失败: ${e.message}`, '', { color: 'var(--danger)', fontSize: '12px' }));
        }
      }
      jwt.addEventListener('input', decode);
      loadSample();
    </script>
    </body></html>
    """

    // MARK: - 4. Focus Timer
    private static let focusTimerHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>番茄专注钟 · Focus Timer</title>\(sharedShellHead)
    <style>
      .clock-face { font-size: clamp(2.5rem, 1.5rem + 5cqi, 4.25rem); font-weight: 700; letter-spacing: 2px; text-align: center;
        font-variant-numeric: tabular-nums; margin: 18px 0 8px; }
      .bar { height: 6px; border-radius: 999px; background: var(--input); overflow: hidden; margin: 14px 0 18px; }
      .bar-fill { height: 100%; width: 100%; background: var(--accent); transform-origin: left center; transform: scaleX(0); }
      @media (prefers-reduced-motion: no-preference) {
        .bar-fill { transition: transform .25s linear; }
      }
    </style>
    </head><body>
    <main class="wrap">
      <div class="card" style="text-align:center;">
        <div class="row" style="justify-content:center;" id="modes"></div>
        <div id="clock" class="clock-face mono">25:00</div>
        <div id="modeLabel" class="muted" aria-live="polite">专注模式 · 25 分钟</div>
        <div class="bar" role="progressbar" aria-label="专注进度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0" id="barWrap"><div id="fill" class="bar-fill"></div></div>
        <div class="row" style="justify-content:center;gap:10px;">
          <button type="button" class="primary" id="toggleBtn" style="min-width:110px;padding:9px 18px;font-size:13px;" onclick="toggle()">开始专注</button>
          <button type="button" onclick="reset()" style="padding:9px 16px;">重置</button>
        </div>
      </div>
      <div class="card">
        <div class="row" style="justify-content:space-between;">
          <div>
            <span class="cap" style="margin:0;">今日完成番茄</span>
            <div style="font-size:22px;font-weight:700;margin-top:4px;" id="doneCount" aria-live="polite">0 次</div>
          </div>
          <div style="text-align:right;">
            <label class="cap" for="customMin" style="margin:0;">自定义分钟</label>
            <div class="row" style="margin-top:4px;">
              <input id="customMin" type="number" min="1" max="180" value="45" style="width:72px;text-align:center;" />
              <button type="button" onclick="setCustom()">设定</button>
            </div>
          </div>
        </div>
      </div>
    </main>
    <script>
      const MODES = [['番茄 25分', 25*60], ['短休 5分', 5*60], ['长休 15分', 15*60]];
      let total = 25*60, left = 25*60, timer = null, activeIdx = 0, doneToday = 0;
      const nowLocal = new Date();
      const todayKey = `focus-${nowLocal.getFullYear()}-${String(nowLocal.getMonth() + 1).padStart(2, '0')}-${String(nowLocal.getDate()).padStart(2, '0')}`;
      const clock = document.getElementById('clock'), fill = document.getElementById('fill'),
            barWrap = document.getElementById('barWrap'),
            toggleBtn = document.getElementById('toggleBtn'), modeLabel = document.getElementById('modeLabel'),
            doneCount = document.getElementById('doneCount'), modesEl = document.getElementById('modes');
      function renderModes() {
        modesEl.innerHTML = '';
        MODES.forEach(([label, sec], idx) => {
          const b = document.createElement('button');
          b.className = 'chip' + (idx === activeIdx ? ' active' : '');
          b.textContent = label;
          b.onclick = () => { stop(); activeIdx = idx; total = sec; left = sec; modeLabel.textContent = label; renderModes(); renderClock(); };
          modesEl.appendChild(b);
        });
      }
      function renderClock() {
        const m = String(Math.floor(left / 60)).padStart(2, '0');
        const s = String(left % 60).padStart(2, '0');
        clock.textContent = `${m}:${s}`;
        const ratio = Math.min(1, Math.max(0, (total - left) / Math.max(1, total)));
        const pct = Math.round(ratio * 100);
        fill.style.transform = `scaleX(${ratio.toFixed(4)})`;
        barWrap?.setAttribute('aria-valuenow', String(pct));
      }
      function stop() { if (timer) { clearInterval(timer); timer = null; } toggleBtn.textContent = '开始专注'; }
      function toggle() {
        if (timer) { stop(); return; }
        if (left <= 0) { left = total; renderClock(); }
        toggleBtn.textContent = '暂停';
        timer = setInterval(() => {
          if (left > 0) { left--; renderClock(); }
          else {
            stop();
            const isFocusSession = (activeIdx === 0 || activeIdx === -1);
            if (isFocusSession) {
              doneToday++;
              doneCount.textContent = doneToday + ' 次';
              window.nookbox?.setStorage(todayKey, String(doneToday));
            }
            window.nookbox?.notify(isFocusSession ? '计时完成！休息一下吧' : '休息结束，准备开始下一轮专注');
          }
        }, 1000);
      }
      function reset() { stop(); left = total; renderClock(); }
      function setCustom() {
        const mins = Math.max(1, Math.min(180, parseInt(document.getElementById('customMin').value, 10) || 25));
        stop(); activeIdx = -1; total = mins * 60; left = total;
        modeLabel.textContent = `自定义 · ${mins} 分钟`; renderModes(); renderClock();
      }
      (async () => {
        const saved = await window.nookbox?.getStorage(todayKey);
        if (saved) { doneToday = parseInt(saved, 10) || 0; doneCount.textContent = doneToday + ' 次'; }
      })();
      renderModes(); renderClock();
    </script>
    </body></html>
    """

    // MARK: - 5. Sticky Notes
    private static let stickyNotesHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>便签草稿本 · Sticky Notes</title>\(sharedShellHead)
    <style>
      .layout { display: grid; grid-template-columns: 210px 1fr; gap: 12px; flex: 1; min-height: 0; }
      .note-list { display: flex; flex-direction: column; gap: 6px; overflow: auto; flex: 1; min-height: 0; contain: layout style; }
      .note-item { width: 100%; text-align: left; padding: 8px 10px; border-radius: 8px;
        border: 1px solid var(--line); background: var(--input); cursor: pointer; font-weight: 400; }
      .note-item:nth-child(n + 10) { content-visibility: auto; contain-intrinsic-size: auto none auto 52px; }
      .note-item.active { border-color: var(--accent); background: var(--accent-soft); }
      .note-title { font-weight: 600; font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
      @container plugin (width < 520px) {
        .layout { grid-template-columns: 1fr; }
        .note-list { max-height: 150px; }
      }
    </style>
    </head><body>
    <main class="wrap" style="height:100%;">
      <div class="layout">
        <div class="card" style="display:flex;flex-direction:column;gap:8px;min-height:0;">
          <div class="row">
            <input id="q" aria-label="搜索便签" placeholder="搜索便签…" style="flex:1;font-family:inherit;" />
            <button type="button" class="primary" aria-label="新建便签" onclick="addNote()">+</button>
          </div>
          <div id="list" class="note-list"></div>
        </div>
        <div class="card" style="display:flex;flex-direction:column;gap:8px;min-height:0;">
          <div class="row">
            <input id="title" aria-label="便签标题" placeholder="便签标题" style="flex:1;font-family:inherit;font-weight:600;" />
            <button type="button" onclick="nbCopy(body.value, '已复制便签')">复制</button>
            <button type="button" onclick="delNote()" style="color:var(--danger);">删除</button>
          </div>
          <textarea id="body" aria-label="便签正文" style="flex:1;min-height:200px;font-family:inherit;line-height:1.6;" placeholder="随时记录灵感、待办或临时代码片段（自动本机保存）…"></textarea>
          <div class="row" style="justify-content:space-between;">
            <span id="stats" class="muted">0 字 · 0 行</span>
            <span class="muted">自动保存在本机</span>
          </div>
        </div>
      </div>
    </main>
    <script>
      let notes = [], activeId = null, saveTimer = null, dirty = false;
      const q = document.getElementById('q'), list = document.getElementById('list'),
            titleEl = document.getElementById('title'), body = document.getElementById('body'),
            stats = document.getElementById('stats');
      function flushSave() {
        if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
        if (!dirty) return;
        dirty = false;
        window.nookbox?.setStorage('notes_v1', JSON.stringify(notes));
      }
      function save(immediate) {
        dirty = true;
        if (immediate) { flushSave(); return; }
        if (saveTimer) clearTimeout(saveTimer);
        saveTimer = setTimeout(flushSave, 250);
      }
      window.addEventListener('pagehide', flushSave);
      document.addEventListener('visibilitychange', () => { if (document.hidden) flushSave(); });
      function current() { return notes.find(n => n.id === activeId); }
      function updateStats() {
        const t = body.value;
        stats.textContent = `${t.length} 字 · ${t ? t.split('\\n').length : 0} 行`;
      }
      function render() {
        const kw = q.value.trim().toLowerCase();
        const frag = document.createDocumentFragment();
        notes.filter(n => !kw || n.title.toLowerCase().includes(kw) || n.body.toLowerCase().includes(kw)).forEach(n => {
          const el = document.createElement('button');
          el.type = 'button';
          el.dataset.id = n.id;
          el.className = 'note-item' + (n.id === activeId ? ' active' : '');
          if (n.id === activeId) el.setAttribute('aria-current', 'true');
          const tDiv = document.createElement('div');
          tDiv.className = 'note-title';
          tDiv.textContent = n.title || '未命名便签';
          const dDiv = document.createElement('div');
          dDiv.className = 'muted';
          dDiv.textContent = new Date(n.updatedAt).toLocaleDateString();
          el.append(tDiv, dDiv);
          el.onclick = () => select(n.id);
          frag.appendChild(el);
        });
        list.replaceChildren(frag);
      }
      function select(id) {
        activeId = id;
        const n = current();
        titleEl.value = n ? n.title : '';
        body.value = n ? n.body : '';
        updateStats(); render();
      }
      function addNote() {
        const n = { id: 'n_' + Date.now(), title: '新便签', body: '', updatedAt: Date.now() };
        notes.unshift(n); save(true); select(n.id); titleEl.focus();
      }
      function delNote() {
        if (!activeId) return;
        notes = notes.filter(n => n.id !== activeId);
        if (!notes.length) notes.push({ id: 'n_' + Date.now(), title: '欢迎使用便签', body: '', updatedAt: Date.now() });
        save(true); select(notes[0].id);
      }
      titleEl.addEventListener('input', () => {
        const n = current(); if (!n) return;
        n.title = titleEl.value; n.updatedAt = Date.now();
        save(false);
        const activeBtn = list.querySelector('.note-item.active .note-title');
        if (activeBtn && !q.value.trim()) {
          activeBtn.textContent = n.title || '未命名便签';
        } else {
          render();
        }
      });
      body.addEventListener('input', () => {
        const n = current(); if (!n) return;
        n.body = body.value; n.updatedAt = Date.now();
        updateStats(); save(false);
        if (q.value.trim()) render();
      });
      q.addEventListener('input', render);
      (async () => {
        try {
          const raw = await window.nookbox?.getStorage('notes_v1');
          if (raw) notes = JSON.parse(raw);
        } catch {}
        if (!Array.isArray(notes) || !notes.length) {
          notes = [{ id: 'n_welcome', title: '快捷草稿', body: '在这里记录临时想法、会议要点或待办事项，所有内容都会自动持久化保存在本机。', updatedAt: Date.now() }];
        }
        select(notes[0].id);
      })();
    </script>
    </body></html>
    """

    // MARK: - 6. Unit & Base Converter
    private static let unitConverterHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>单位与进制换算 · Unit & Base Converter</title>\(sharedShellHead)</head><body>
    <main class="wrap">
      <div class="card">
        <span class="cap">进制实时互转（Binary / Octal / Decimal / Hex）</span>
        <div class="grid2">
          <div><label class="cap" for="dec">十进制 (DEC)</label><div class="row"><input id="dec" value="255" style="flex:1;" /><button type="button" class="chip" onclick="nbCopy(dec.value,'已复制十进制')">复制</button></div></div>
          <div><label class="cap" for="hex">十六进制 (HEX)</label><div class="row"><input id="hex" value="FF" style="flex:1;" /><button type="button" class="chip" onclick="nbCopy('0x'+hex.value,'已复制十六进制')">复制</button></div></div>
          <div><label class="cap" for="bin">二进制 (BIN)</label><div class="row"><input id="bin" value="11111111" style="flex:1;" /><button type="button" class="chip" onclick="nbCopy(bin.value,'已复制二进制')">复制</button></div></div>
          <div><label class="cap" for="oct">八进制 (OCT)</label><div class="row"><input id="oct" value="377" style="flex:1;" /><button type="button" class="chip" onclick="nbCopy(oct.value,'已复制八进制')">复制</button></div></div>
        </div>
      </div>
      <div class="grid2">
        <div class="card">
          <label class="cap" for="sVal">存储容量换算（1024 进制）</label>
          <div class="row" style="margin-bottom:8px;">
            <input id="sVal" type="number" value="1024" style="flex:1;" />
            <select id="sUnit" aria-label="存储单位" style="width:92px;"><option>B</option><option>KB</option><option selected>MB</option><option>GB</option><option>TB</option></select>
          </div>
          <pre id="sOut" style="background:var(--input);padding:10px;border-radius:8px;border:1px solid var(--line);line-height:1.7;"></pre>
        </div>
        <div class="card">
          <span class="cap">CSS 像素 ↔ REM & 温度换算</span>
          <div class="row" style="margin-bottom:8px;">
            <div style="flex:1;"><label class="cap" for="rootPx">Root (px)</label><input id="rootPx" type="number" value="16" /></div>
            <div style="flex:1;"><label class="cap" for="px">px</label><input id="px" type="number" value="24" /></div>
            <div style="flex:1;"><label class="cap" for="rem">rem</label><input id="rem" type="number" step="0.0625" value="1.5" /></div>
          </div>
          <div class="row">
            <div style="flex:1;"><label class="cap" for="cel">摄氏度 (°C)</label><input id="cel" type="number" value="25" /></div>
            <div style="flex:1;"><label class="cap" for="fah">华氏度 (°F)</label><input id="fah" type="number" value="77" /></div>
          </div>
        </div>
      </div>
    </main>
    <script>
      const dec=document.getElementById('dec'), hex=document.getElementById('hex'), bin=document.getElementById('bin'), oct=document.getElementById('oct');
      function fromBigInt(n, skip) {
        if (skip !== dec) dec.value = n.toString(10);
        if (skip !== hex) hex.value = n.toString(16).toUpperCase();
        if (skip !== bin) bin.value = n.toString(2);
        if (skip !== oct) oct.value = n.toString(8);
      }
      function bindBase(el, prefix, re) {
        el.addEventListener('input', () => {
          const v = el.value.trim().replace(/^0[xXbBoO]/, '');
          if (!v || !re.test(v)) return;
          try { fromBigInt(BigInt(prefix + v), el); } catch {}
        });
      }
      bindBase(dec, '', /^\\d+$/); bindBase(hex, '0x', /^[0-9a-fA-F]+$/);
      bindBase(bin, '0b', /^[01]+$/); bindBase(oct, '0o', /^[0-7]+$/);

      const sVal=document.getElementById('sVal'), sUnit=document.getElementById('sUnit'), sOut=document.getElementById('sOut');
      const units=['B','KB','MB','GB','TB'];
      function updateStorage() {
        const v = parseFloat(sVal.value); if (Number.isNaN(v)) return;
        const bytes = v * Math.pow(1024, units.indexOf(sUnit.value));
        sOut.textContent = units.map((u, i) => `${u.padEnd(3,' ')}: ${(bytes / Math.pow(1024, i)).toLocaleString(undefined,{maximumFractionDigits:4})}`).join('\\n');
      }
      sVal.addEventListener('input', updateStorage); sUnit.addEventListener('change', updateStorage); updateStorage();

      const rootPx=document.getElementById('rootPx'), px=document.getElementById('px'), rem=document.getElementById('rem');
      px.addEventListener('input', () => { const r = parseFloat(rootPx.value)||16; rem.value = (+px.value / r).toFixed(4).replace(/\\.?0+$/,''); });
      rem.addEventListener('input', () => { const r = parseFloat(rootPx.value)||16; px.value = (+rem.value * r).toFixed(2).replace(/\\.?0+$/,''); });
      rootPx.addEventListener('input', () => { const r = parseFloat(rootPx.value)||16; rem.value = (+px.value / r).toFixed(4).replace(/\\.?0+$/,''); });

      const cel=document.getElementById('cel'), fah=document.getElementById('fah');
      cel.addEventListener('input', () => { const c = parseFloat(cel.value); if (!Number.isNaN(c)) fah.value = (c * 9/5 + 32).toFixed(2).replace(/\\.?0+$/,''); });
      fah.addEventListener('input', () => { const f = parseFloat(fah.value); if (!Number.isNaN(f)) cel.value = ((f - 32) * 5/9).toFixed(2).replace(/\\.?0+$/,''); });
    </script>
    </body></html>
    """

    // MARK: - 7. SVG Studio
    private static let svgStudioHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>SVG 预览与优化 · SVG Studio</title>\(sharedShellHead)
    <style>
      .stage { flex: 1; min-height: 240px; border-radius: 10px; border: 1px solid var(--line);
        display: flex; align-items: center; justify-content: center; padding: 20px; overflow: hidden; }
      .stage.checker { background-image: linear-gradient(45deg, rgba(128,128,128,.12) 25%, transparent 25%),
        linear-gradient(-45deg, rgba(128,128,128,.12) 25%, transparent 25%),
        linear-gradient(45deg, transparent 75%, rgba(128,128,128,.12) 75%),
        linear-gradient(-45deg, transparent 75%, rgba(128,128,128,.12) 75%);
        background-size: 16px 16px; background-position: 0 0, 0 8px, 8px -8px, -8px 0; }
      .stage.light { background: #ffffff; }
      .stage.darkbg { background: #14171d; }
      .stage svg { max-width: 100%; max-height: 260px; }
    </style>
    </head><body>
    <main class="wrap" style="height:100%;">
      <div class="grid2" style="flex:1;">
        <div class="card" style="display:flex;flex-direction:column;gap:8px;">
          <div class="row" style="justify-content:space-between;">
            <label class="cap" for="code" style="margin:0;">SVG 源码</label>
            <div class="row">
              <button type="button" class="chip" onclick="minify()">压缩精简</button>
              <button type="button" class="chip" onclick="nbCopy(code.value, '已复制 SVG')">复制 SVG</button>
            </div>
          </div>
          <textarea id="code" style="flex:1;min-height:280px;"><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" width="120" height="120">
      <defs>
        <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0%" stop-color="#2563EB"/>
          <stop offset="100%" stop-color="#06B6D4"/>
        </linearGradient>
      </defs>
      <rect x="10" y="10" width="100" height="100" rx="24" fill="url(#g)"/>
      <path d="M40 78V42l40 36V42" fill="none" stroke="#fff" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"/>
    </svg></textarea>
          <div id="meta" class="muted" aria-live="polite"></div>
        </div>
        <div class="card" style="display:flex;flex-direction:column;gap:10px;">
          <div class="row" style="justify-content:space-between;">
            <span class="cap" style="margin:0;">实时预览</span>
            <div class="row">
              <button type="button" class="chip active" onclick="setBg('checker', this)">棋盘格</button>
              <button type="button" class="chip" onclick="setBg('light', this)">白底</button>
              <button type="button" class="chip" onclick="setBg('darkbg', this)">深底</button>
            </div>
          </div>
          <div id="stage" class="stage checker"></div>
          <div class="row">
            <button type="button" class="primary" onclick="copyDataURI()">复制 Data URI</button>
            <button type="button" onclick="copyCSS()">复制 CSS background</button>
          </div>
        </div>
      </div>
    </main>
    <script>
      const code = document.getElementById('code'), stage = document.getElementById('stage'), meta = document.getElementById('meta');
      const BLOCKED_TAGS = new Set(['script', 'foreignobject', 'iframe', 'object', 'embed', 'audio', 'video', 'link', 'meta', 'style']);
      function sanitizeSVGNode(node) {
        if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.textContent || '');
        if (node.nodeType !== Node.ELEMENT_NODE) return null;
        const tag = node.localName.toLowerCase();
        if (BLOCKED_TAGS.has(tag)) return null;
        const clean = document.createElementNS('http://www.w3.org/2000/svg', node.localName);
        for (const attr of Array.from(node.attributes)) {
          const name = attr.name.toLowerCase();
          const val = attr.value.trim();
          if (name.startsWith('on')) continue;
          if ((name === 'href' || name === 'xlink:href' || name === 'src') && !val.startsWith('#')) continue;
          if (/javascript:|vbscript:|data:\\s*text\\/html/i.test(val)) continue;
          clean.setAttribute(attr.name, attr.value);
        }
        for (const child of Array.from(node.childNodes)) {
          const safeChild = sanitizeSVGNode(child);
          if (safeChild) clean.appendChild(safeChild);
        }
        return clean;
      }
      function render() {
        stage.replaceChildren();
        const parser = new DOMParser();
        const doc = parser.parseFromString(code.value, 'image/svg+xml');
        const root = doc.documentElement;
        const bytes = new Blob([code.value]).size;
        if (!root || root.localName.toLowerCase() !== 'svg' || doc.querySelector('parsererror')) {
          meta.textContent = `体积: ${bytes} B · 未检测到有效 <svg>`;
          return;
        }
        const safeSvg = sanitizeSVGNode(root);
        if (safeSvg) stage.appendChild(safeSvg);
        const vb = safeSvg ? (safeSvg.getAttribute('viewBox') || `${safeSvg.getAttribute('width')||'?'}×${safeSvg.getAttribute('height')||'?'}`) : '未检测到 <svg>';
        meta.textContent = `体积: ${bytes} B · viewBox: ${vb}`;
      }
      function minify() {
        code.value = code.value.replace(/<!--[\\s\\S]*?-->/g, '').replace(/>\\s+</g, '><').replace(/\\s{2,}/g, ' ').trim();
        render();
      }
      function setBg(cls, btn) {
        stage.className = 'stage ' + cls;
        btn.parentElement.querySelectorAll('button').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
      }
      function makeURI() { return 'data:image/svg+xml;utf8,' + encodeURIComponent(code.value.trim()); }
      function copyDataURI() { nbCopy(makeURI(), '已复制 Data URI'); }
      function copyCSS() { nbCopy(`background-image: url("${makeURI()}");`, '已复制 CSS'); }
      let svgRaf = 0;
      function scheduleRender() {
        if (svgRaf) return;
        svgRaf = requestAnimationFrame(() => { svgRaf = 0; render(); });
      }
      code.addEventListener('input', scheduleRender);
      render();
    </script>
    </body></html>
    """

    // MARK: - 8. World Clock & Timezone
    private static let worldClockHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><title>世界时钟与时区换算 · World Clock</title>\(sharedShellHead)
    <style>
      .city-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
      .city { width: 100%; text-align: left; background: var(--panel); border: 1px solid var(--line); border-radius: 12px; padding: 12px 14px;
        display: flex; justify-content: space-between; align-items: center; font-weight: 400; }
      .time { font-size: 22px; font-weight: 700; font-variant-numeric: tabular-nums; }
      @container plugin (width < 520px) {
        .city-grid { grid-template-columns: 1fr; }
      }
    </style>
    </head><body>
    <main class="wrap">
      <div class="card">
        <div class="row" style="justify-content:space-between;margin-bottom:6px;">
          <label class="cap" for="slider" style="margin:0;">时间偏移滑块（跨时区排会）</label>
          <div class="row">
            <span id="offsetBadge" class="badge" aria-live="polite">当前实时</span>
            <button type="button" class="chip" onclick="resetOffset()">回到现在</button>
          </div>
        </div>
        <input id="slider" type="range" min="-12" max="12" step="0.5" value="0" style="padding:0;border:none;background:transparent;" />
      </div>
      <div id="cities" class="city-grid"></div>
    </main>
    <script>
      const CITIES = [
        ['北京 / 上海', 'Asia/Shanghai', 'CST'],
        ['东京', 'Asia/Tokyo', 'JST'],
        ['新加坡', 'Asia/Singapore', 'SGT'],
        ['伦敦', 'Europe/London', 'GMT/BST'],
        ['纽约', 'America/New_York', 'EST/EDT'],
        ['旧金山', 'America/Los_Angeles', 'PST/PDT'],
        ['悉尼', 'Australia/Sydney', 'AEST'],
        ['协调世界时', 'UTC', 'UTC']
      ];
      const slider = document.getElementById('slider'), badge = document.getElementById('offsetBadge'), grid = document.getElementById('cities');
      const cityRows = CITIES.map(([name, tz, code]) => {
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'city';
        const left = document.createElement('div');
        const nameLine = document.createElement('div');
        nameLine.style.fontWeight = '600';
        nameLine.textContent = name + ' ';
        const codeSpan = document.createElement('span');
        codeSpan.className = 'muted';
        codeSpan.textContent = code;
        nameLine.appendChild(codeSpan);
        const dateLine = document.createElement('div');
        dateLine.className = 'muted';
        left.append(nameLine, dateLine);
        const timeDiv = document.createElement('div');
        timeDiv.className = 'time mono';
        btn.append(left, timeDiv);
        return {
          name, code, btn, dateLine, timeDiv,
          liveFmt: new Intl.DateTimeFormat('zh-CN', { timeZone: tz, hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false }),
          offsetFmt: new Intl.DateTimeFormat('zh-CN', { timeZone: tz, hour: '2-digit', minute: '2-digit', hour12: false }),
          dateFmt: new Intl.DateTimeFormat('zh-CN', { timeZone: tz, month: '2-digit', day: '2-digit', weekday: 'short' })
        };
      });
      grid.replaceChildren(...cityRows.map(r => r.btn));
      function resetOffset() { slider.value = 0; render(); }
      grid.addEventListener('click', (e) => {
        const btn = e.target.closest('button.city');
        if (btn && btn.dataset.copy) nbCopy(btn.dataset.copy, '已复制时间');
      });
      function render() {
        const hrs = parseFloat(slider.value) || 0;
        const isLive = hrs === 0;
        badge.textContent = isLive ? '当前实时' : `${hrs > 0 ? '+' : ''}${hrs} 小时`;
        const target = new Date(Date.now() + hrs * 3600 * 1000);
        for (const row of cityRows) {
          const time = (isLive ? row.liveFmt : row.offsetFmt).format(target);
          const date = row.dateFmt.format(target);
          const copyVal = `${row.name} (${row.code}): ${date} ${time}`;
          row.btn.dataset.copy = copyVal;
          row.btn.setAttribute('aria-label', `复制 ${copyVal}`);
          if (row.dateLine.textContent !== date) row.dateLine.textContent = date;
          if (row.timeDiv.textContent !== time) row.timeDiv.textContent = time;
        }
      }
      let clockTimer = null;
      function startClock() {
        if (clockTimer) return;
        clockTimer = setInterval(() => {
          if (!document.hidden && parseFloat(slider.value) === 0) render();
        }, 1000);
      }
      function stopClock() {
        if (!clockTimer) return;
        clearInterval(clockTimer);
        clockTimer = null;
      }
      document.addEventListener('visibilitychange', () => {
        if (document.hidden) { stopClock(); }
        else { render(); startClock(); }
      });
      slider.addEventListener('input', render);
      render();
      startClock();
    </script>
    </body></html>
    """
}
