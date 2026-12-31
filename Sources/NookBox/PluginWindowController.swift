import AppKit
import SwiftUI
import WebKit

/// Reusable title bar for standalone native macOS plugin windows, matching the
/// visual chrome of Web plugin windows (icon tile, title, badge, pin button).
struct NativePluginTitleBar: View {
    let title: String
    let symbol: String
    let accentColor: Color
    var badgeText: String = L("内置原生")
    @ObservedObject var session: PluginRuntimeSession
    let onTogglePin: (Bool) -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(accentColor.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text(badgeText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.12), in: Capsule())
            }
            .padding(.leading, 82)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let onOpenSettings {
                    Button(action: onOpenSettings) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(width: 28, height: 28)
                            .background(Palette.controlBg,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(Palette.line, lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                    .help(L("偏好设置"))
                    .accessibilityLabel(L("偏好设置"))
                }

                Button {
                    session.isPinned.toggle()
                    onTogglePin(session.isPinned)
                } label: {
                    Image(systemName: session.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(session.isPinned ? .white : Palette.secondaryInk)
                        .frame(width: 28, height: 28)
                        .background(session.isPinned ? Palette.accent : Palette.controlBg,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(session.isPinned ? Palette.accent : Palette.line, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                .help(session.isPinned ? L("取消置顶窗口") : L("置顶窗口"))
                .accessibilityLabel(session.isPinned ? L("取消置顶窗口") : L("置顶窗口"))
            }
            .padding(.trailing, 14)
        }
        .frame(height: 44)
        .background(Palette.barBg)
        .alignWindowTrafficLights(headerHeight: 44, leadingInset: 16)
    }
}

/// Independent window wrapper for built-in native plugins (e.g. System Monitor).
struct NativePluginWindowHostView<Content: View>: View {
    let descriptor: NativePluginDescriptor
    @ObservedObject var model: AppModel
    @ObservedObject var session: PluginRuntimeSession
    let onTogglePin: (Bool) -> Void
    var onOpenSettings: (() -> Void)? = nil
    private let content: () -> Content

    init(
        descriptor: NativePluginDescriptor,
        model: AppModel,
        session: PluginRuntimeSession,
        onTogglePin: @escaping (Bool) -> Void,
        onOpenSettings: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.descriptor = descriptor
        self.model = model
        self.session = session
        self.onTogglePin = onTogglePin
        self.onOpenSettings = onOpenSettings
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            NativePluginTitleBar(
                title: descriptor.manifest.localizedName,
                symbol: descriptor.manifest.symbol,
                accentColor: descriptor.manifest.accentColor,
                session: session,
                onTogglePin: onTogglePin,
                onOpenSettings: onOpenSettings
            )
            Rectangle().fill(Palette.line).frame(height: 1)
            content()
        }
        .ignoresSafeArea(.container, edges: .top)
        .id(model.appLanguage.rawValue)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
    }
}

/// Standalone independent window view for the built-in System Monitor native plugin.
struct StandaloneSystemMonitorPluginView: View {
    let descriptor: NativePluginDescriptor
    @ObservedObject var status: SystemStatusController
    @ObservedObject var model: AppModel
    @ObservedObject var session: PluginRuntimeSession
    let onTogglePin: (Bool) -> Void
    let onToggleDesktopIcons: () -> Void
    @StateObject private var viewModel = SystemToolkitViewModel()

    var body: some View {
        NativePluginWindowHostView(
            descriptor: descriptor,
            model: model,
            session: session,
            onTogglePin: onTogglePin
        ) {
            SystemToolkitView(
                status: status,
                model: model,
                viewModel: viewModel,
                onToggleDesktopIcons: onToggleDesktopIcons,
                onLockScreen: { SystemPowerExecutor.perform(.lockScreen) },
                onScreenSaver: { SystemPowerExecutor.perform(.screenSaver) },
                onEmptyTrash: { SystemPowerExecutor.perform(.emptyTrash) }
            )
        }
    }
}

/// Independent macOS window hosting a single NookBox plugin instance.
final class PluginWindow: NSWindow {
    let pluginID: String

    init(pluginID: String, contentRect: NSRect) {
        self.pluginID = pluginID
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        tabbingMode = .disallowed
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
    }
}

@MainActor
final class PluginRuntimeSession: ObservableObject {
    @Published var isPinned = false
    @Published var reloadToken = UUID()
    @Published var toastText: String?
    private var toastTask: Task<Void, Never>?

    func showToast(_ message: String) {
        toastText = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            self?.toastText = nil
        }
    }
}

struct PluginRuntimeView: View {
    let plugin: InstalledPlugin
    @ObservedObject var model: AppModel
    @ObservedObject var manager: PluginManager
    @ObservedObject var session: PluginRuntimeSession
    let onCopyText: (String) -> Void
    let onTogglePin: (Bool) -> Void
    let onRevealInFinder: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var themePayload: PluginThemePayload {
        PluginThemePayload(
            dark: colorScheme == .dark,
            accentHex: currentAccentHex,
            language: model.appLanguage.resolved.rawValue
        )
    }

    private var currentAccentHex: String {
        if model.accentColor == .custom,
           let normalized = AppAccentColor.normalizedHex(model.customAccentHex) {
            return normalized
        }
        return AppAccentColor.hexString(from: model.accentColor.lightNSColor)
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Rectangle().fill(Palette.line).frame(height: 1)
            ZStack(alignment: .bottom) {
                PluginWebView(
                    plugin: plugin,
                    manager: manager,
                    theme: themePayload,
                    reloadToken: session.reloadToken,
                    onCopyText: { text in
                        onCopyText(text)
                    },
                    onNotify: { msg in
                        session.showToast(msg)
                    }
                )
                if let toastText = session.toastText, !toastText.isEmpty {
                    Text(toastText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 0.92)))
                        )
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                        .padding(.bottom, 16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: session.toastText)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .background {
            Button("") { session.reloadToken = UUID() }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
    }

    private var titleBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: plugin.manifest.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(plugin.manifest.accentColor)
                    .frame(width: 24, height: 24)
                    .background(plugin.manifest.accentColor.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                Text(plugin.manifest.localizedName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text("v\(plugin.manifest.version)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.badgeBg, in: Capsule())
            }
            .padding(.leading, 82)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                titleBarButton(
                    symbol: session.isPinned ? "pin.fill" : "pin",
                    active: session.isPinned,
                    help: session.isPinned ? L("取消置顶窗口") : L("置顶窗口")
                ) {
                    session.isPinned.toggle()
                    onTogglePin(session.isPinned)
                }
                titleBarButton(
                    symbol: "arrow.clockwise",
                    active: false,
                    help: "\(L("重新加载")) (⌘R)"
                ) {
                    session.reloadToken = UUID()
                }
                titleBarButton(
                    symbol: "folder",
                    active: false,
                    help: L("在访达中显示")
                ) {
                    onRevealInFinder()
                }
            }
            .padding(.trailing, 14)
        }
        .frame(height: 44)
        .background(Palette.barBg)
        .alignWindowTrafficLights(headerHeight: 44, leadingInset: 16)
    }

    private func titleBarButton(symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? .white : Palette.secondaryInk)
                .frame(width: 28, height: 28)
                .background(active ? Palette.accent : Palette.controlBg,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(active ? Palette.accent : Palette.line, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PluginThemePayload: Equatable {
    let dark: Bool
    let accentHex: String
    let language: String

    var jsObjectLiteral: String {
        let escapedAccent = accentHex.replacingOccurrences(of: "\"", with: "")
        let escapedLang = language.replacingOccurrences(of: "\"", with: "")
        return "{dark:\(dark ? "true" : "false"),accentHex:\"\(escapedAccent)\",language:\"\(escapedLang)\"}"
    }
}

struct PluginWebView: NSViewRepresentable {
    let plugin: InstalledPlugin
    let manager: PluginManager
    let theme: PluginThemePayload
    let reloadToken: UUID
    let onCopyText: (String) -> Void
    let onNotify: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            plugin: plugin,
            manager: manager,
            initialTheme: theme,
            onCopyText: onCopyText,
            onNotify: onNotify
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(WeakPluginScriptMessageHandler(target: context.coordinator), name: "nookboxBridge")
        let bridgeScript = WKUserScript(
            source: Self.bridgeJS(initialTheme: theme),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(bridgeScript)

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.loadEntry()
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onCopyText = onCopyText
        context.coordinator.onNotify = onNotify
        if context.coordinator.lastTheme != theme {
            context.coordinator.lastTheme = theme
            context.coordinator.pushTheme(theme)
        }
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.loadEntry()
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        let cleanup = {
            nsView.stopLoading()
            nsView.configuration.userContentController.removeAllUserScripts()
            nsView.configuration.userContentController.removeScriptMessageHandler(forName: "nookboxBridge")
            nsView.navigationDelegate = nil
            nsView.loadHTMLString("", baseURL: nil)
            coordinator.webView = nil
        }
        var cleaned = false
        let finishOnce = {
            guard !cleaned else { return }
            cleaned = true
            cleanup()
        }
        // Trigger pagehide/flush before detaching the message bridge so debounced
        // plugin saves (e.g., Sticky Notes) are not silently dropped on window close,
        // with a short fallback guard in case WebContent never invokes the callback.
        nsView.evaluateJavaScript("window.dispatchEvent(new Event('pagehide'));") { _, _ in
            finishOnce()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            finishOnce()
        }
    }

    private static func bridgeJS(initialTheme: PluginThemePayload) -> String {
        """
        (function() {
          let __theme = \(initialTheme.jsObjectLiteral);
          const __pending = new Map();
          let __seq = 0;
          function post(payload) {
            try { window.webkit.messageHandlers.nookboxBridge.postMessage(payload); } catch (e) {}
          }
          function callAsync(action, extra) {
            return new Promise((resolve) => {
              const id = 'cb_' + (++__seq);
              __pending.set(id, resolve);
              post(Object.assign({ action, callbackId: id }, extra || {}));
            });
          }
          window.__nookboxResolve = function(id, value) {
            const fn = __pending.get(id);
            if (fn) { __pending.delete(id); fn(value); }
          };
          window.__nookboxSetTheme = function(t) {
            __theme = t;
            window.dispatchEvent(new CustomEvent('nookbox-theme-change', { detail: t }));
          };
          window.nookbox = {
            getTheme: function() { return Object.assign({}, __theme); },
            copyText: function(text) { post({ action: 'copyText', text: String(text ?? '') }); },
            notify: function(message) { post({ action: 'notify', message: String(message ?? '') }); },
            openURL: function(url) { post({ action: 'openURL', url: String(url ?? '') }); },
            readClipboard: function() { return callAsync('readClipboard'); },
            getStorage: function(key) { return callAsync('getStorage', { key: String(key ?? '') }); },
            setStorage: function(key, value) { post({ action: 'setStorage', key: String(key ?? ''), value: value == null ? null : String(value) }); },
            removeStorage: function(key) { post({ action: 'setStorage', key: String(key ?? ''), value: null }); }
          };
        })();
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let plugin: InstalledPlugin
        let manager: PluginManager
        weak var webView: WKWebView?
        var lastTheme: PluginThemePayload
        var lastReloadToken = UUID()
        var onCopyText: (String) -> Void
        var onNotify: (String) -> Void

        init(
            plugin: InstalledPlugin,
            manager: PluginManager,
            initialTheme: PluginThemePayload,
            onCopyText: @escaping (String) -> Void,
            onNotify: @escaping (String) -> Void
        ) {
            self.plugin = plugin
            self.manager = manager
            self.lastTheme = initialTheme
            self.onCopyText = onCopyText
            self.onNotify = onNotify
        }

        func loadEntry() {
            guard let webView,
                  let entryURL = PluginManager.validatedEntryURL(plugin.manifest.entry, in: plugin.directoryURL) else {
                return
            }
            webView.loadFileURL(entryURL, allowingReadAccessTo: plugin.directoryURL)
        }

        func pushTheme(_ theme: PluginThemePayload) {
            webView?.evaluateJavaScript("window.__nookboxSetTheme && window.__nookboxSetTheme(\(theme.jsObjectLiteral));")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pushTheme(lastTheme)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.isFileURL {
                let rootPath = plugin.directoryURL.standardizedFileURL.resolvingSymlinksInPath().path
                let targetPath = url.standardizedFileURL.resolvingSymlinksInPath().path
                decisionHandler((targetPath == rootPath || targetPath.hasPrefix(rootPath + "/")) ? .allow : .cancel)
                return
            }
            if let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https"),
               navigationAction.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let action = body["action"] as? String else { return }
            switch action {
            case "copyText":
                if let text = body["text"] as? String, !text.isEmpty {
                    onCopyText(text)
                }
            case "notify":
                if let text = body["message"] as? String, !text.isEmpty {
                    onNotify(text)
                }
            case "openURL":
                if let raw = body["url"] as? String,
                   let url = URL(string: raw),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    NSWorkspace.shared.open(url)
                }
            case "readClipboard":
                if let cb = body["callbackId"] as? String {
                    let clip = NSPasteboard.general.string(forType: .string) ?? ""
                    resolveCallback(id: cb, value: clip)
                }
            case "getStorage":
                if let cb = body["callbackId"] as? String, let key = body["key"] as? String {
                    let value = manager.readStorage(for: plugin.id)[key]
                    resolveCallback(id: cb, value: value)
                }
            case "setStorage":
                if let key = body["key"] as? String, !key.isEmpty {
                    let value = body["value"] as? String
                    manager.setStorageValue(value, forKey: key, pluginID: plugin.id)
                }
            default:
                break
            }
        }

        private func resolveCallback(id: String, value: String?) {
            let escapedID = id.replacingOccurrences(of: "'", with: "")
            let jsValue: String
            if let value,
               let data = try? JSONEncoder().encode(value),
               let encoded = String(data: data, encoding: .utf8) {
                jsValue = encoded
            } else {
                jsValue = "null"
            }
            webView?.evaluateJavaScript("window.__nookboxResolve && window.__nookboxResolve('\(escapedID)', \(jsValue));")
        }
    }
}

/// Breaks the strong reference cycle between `WKUserContentController` and `PluginWebView.Coordinator`.
private final class WeakPluginScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
