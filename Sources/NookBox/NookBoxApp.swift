import AppKit
import AVFoundation
import Carbon
import Combine
import Darwin
import OSLog
import Security
import SwiftUI
import UniformTypeIdentifiers

@main
struct NookBoxApp {
    @MainActor static func main() {
        if AppRelauncher.runHelperIfNeeded() { return }
        if FanControlHelper.runIfNeeded() { return }
        AppIdentity.migrateLegacyDataIfNeeded()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class SystemStatusFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Visual effect view masked to an exact-size continuous rounded rectangle at
/// the current window backing scale. Avoids 9-slice `capInsets` masks whose
/// pixel insets double on 1x displays when built from a hardcoded 2x image.
@MainActor
final class RoundedVisualEffectView: NSVisualEffectView {
    let cornerRadius: CGFloat
    private var lastMaskSize: CGSize = .zero
    private var lastMaskScale: CGFloat = 0

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMaskIfNeeded()
    }

    override func layout() {
        super.layout()
        updateMaskIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMaskIfNeeded()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateMaskIfNeeded()
    }

    private func updateMaskIfNeeded() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        guard size != lastMaskSize || scale != lastMaskScale else { return }
        lastMaskSize = size
        lastMaskScale = scale
        maskImage = Self.makeMaskImage(size: size, cornerRadius: cornerRadius, scale: scale)
    }

    private static func makeMaskImage(size: CGSize, cornerRadius: CGFloat, scale: CGFloat) -> NSImage {
        let pixelWidth = max(1, Int(round(size.width * scale)))
        let pixelHeight = max(1, Int(round(size.height * scale)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: size)
        }
        context.scaleBy(x: CGFloat(pixelWidth) / size.width, y: CGFloat(pixelHeight) / size.height)
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        let path = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .path(in: CGRect(origin: .zero, size: size))
            .cgPath
        context.addPath(path)
        context.fillPath()
        guard let cgImage = context.makeImage() else {
            return NSImage(size: size)
        }
        return NSImage(cgImage: cgImage, size: size)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = AppModel()
    private let finderActions = FinderActionsCoordinator()
    private let updater = AppUpdater()
    private var pendingFinderRequest: FinderActionRequest?
    private lazy var finderExtensionRequirement: SecRequirement? = {
        guard let extensionURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("PawShotFinder.appex") else {
            return nil
        }
        var application: SecStaticCode?
        var finderExtension: SecStaticCode?
        var requirement: SecRequirement?
        let nestedCode = SecCSFlags(rawValue: UInt32(kSecCSCheckNestedCode))
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &application) == errSecSuccess,
              let application, SecStaticCodeCheckValidity(application, nestedCode, nil) == errSecSuccess,
              SecStaticCodeCreateWithPath(extensionURL as CFURL, [], &finderExtension) == errSecSuccess,
              let finderExtension,
              SecCodeCopyDesignatedRequirement(finderExtension, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }()
    private var window: NSWindow?
    private var editorWindow: NSWindow!
    private var didFinishLaunching = false
    private var statusItem: NSStatusItem!
    private var statsStatusItem: NSStatusItem?
    private var statusPanel: NSPanel?
    private var statusPanelHosting: NSHostingView<SystemStatusPopoverView>?
    private var statusPanelGlobalMonitor: Any?
    private var statusPanelLocalMonitor: Any?
    private var statusPanelKeyWindowObserver: NSObjectProtocol?
    private var statusPanelTopY: CGFloat?
    private var statusPanelBannerObserver: AnyCancellable?
    private var statusPanelDismissedAt: Date = .distantPast
    private let systemStatus = SystemStatusController()
    private var systemStatsCancellable: AnyCancellable?
    private var statusUpdateBadge: StatusUpdateBadgeView?
    private var statusUpdateBadgeCenterX: NSLayoutConstraint?
    private var collapseUnreadBadge: StatusUpdateBadgeView?
    private let menuBarCollapse = MenuBarCollapseController()
    private let dockPreview = DockPreviewController()
    private let desktopOrganizer = DesktopOrganizerController()
    private var menuBarCollapseMenuItem: NSMenuItem?
    private var updateRecheckTimer: Timer?
    private var wakeUpdateObserver: NSObjectProtocol?
    private var statusMenu: NSMenu?
    private var appUpdateMenuItem: NSMenuItem?
    private var statusUpdateMenuItem: NSMenuItem?
    private var pinnedWindows: [NSWindow] = []
    private var captureController: SelectionCaptureController?
    private var overlayWindow: NSWindow?
    private var screenRegionEditor: ScreenRegionEditorController?
    private var preparedCapture: (snapshot: NSImage, screen: NSScreen)?
    private static let hotkeyLogger = Logger(subsystem: "dev.nookbox.screenshot", category: "hotkeys")
    nonisolated private static let hotkeySignature = OSType(0x53484747)
    private var registeredHotkeys: [UInt32: EventHotKeyRef] = [:]
    private var failedHotkeyIDs: Set<UInt32> = []
    private var hotkeyCaptureState = HotkeyCaptureState()
    private var hotkeyObservers: [NSObjectProtocol] = []
    private var distributedHotkeyObservers: [NSObjectProtocol] = []
    private var hotkeyRecoveryTask: Task<Void, Never>?
    private var lastKeyboardLayoutID: String?
    private var lastHotkeyDispatch: (id: UInt32, at: ContinuousClock.Instant)?
    private var eventHandler: EventHandlerRef?
    private var isRestarting = false
    private var escapeMonitor: Any?
    private var recorder: ScreenRecorder?
    private var recordingWindow: NSWindow?
    private var recordingBorder: NSWindow?
    private var recordingAnnotationOverlay: RecordingAnnotationController?
    private var recordingAnnotationState: RecordingAnnotationState?
    private var pendingRecordings: [RecordingDraft] = []
    private var recordingClipboardTask: Task<Void, Never>?
    private var regionAction: Task<Void, Never>?
    private var silentOCRTask: Task<Void, Never>?
    private var memoryTrimTask: Task<Void, Never>?
    private var idleMemoryWatchdogTimer: Timer?
    private let launchedAt = ContinuousClock.now
    private let ocrToast = OCRToastController()
    private var recordingDraftStore: RecordingDraftStore?
    private var recordingStartup: Task<Void, Never>?
    private var recordingSession: RecordingSession?
    private var recordingEscapeHotkey: EventHotKeyRef?
    private var scrollCapture: ScrollCaptureController?
    private var scrollPanel: ScrollCapturePanel?
    private var scrollBorder: NSWindow?
    private var scrollEscapeHotkey: EventHotKeyRef?
    private var lastExternalApplication: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private var captureReturnApplication: NSRunningApplication?
    private weak var captureReturnOwnWindow: NSWindow?
    private var clipboard: ClipboardHistory!
    private var clipboardWindow: NSWindow?
    private var clipboardMenuItem: NSMenuItem?
    private var clipboardTranslateMenuItem: NSMenuItem?
    private var selectionTranslateMenuItem: NSMenuItem?
    private var variableNameMenuItem: NSMenuItem?
    private var clipboardReturnApplication: NSRunningApplication?
    private weak var clipboardReturnWindow: NSWindow?
    private var clipboardImagePickHandler: ((NSImage, String?) -> Void)?
    private var quickToolWindow: NSPanel?
    private var quickActionsWindow: NSWindow?
    private let pluginManager = PluginManager.shared
    private var pluginWindows: [String: NSWindow] = [:]
    private var pluginSessions: [String: PluginRuntimeSession] = [:]
    private var clipboardMonitorsCancellable: AnyCancellable?
    private var quickToolTopEdge: CGFloat?
    private var quickToolPendingHeight: CGFloat?
    private var quickToolResizeScheduled = false
    private var quickToolReturnApplication: NSRunningApplication?
    private weak var quickToolReturnWindow: NSWindow?
    private var toolboxWindow: NSWindow?
    private var openManagedWindows: Set<ObjectIdentifier> = []
    private var lastCachePruneAt: Date?
    private var selectionTranslationPanel: SelectionTranslationPanel?
    private var selectionTranslationGlobalClickMonitor: Any?
    private var selectionTranslationLocalClickMonitor: Any?
    private var qrCodePanel: QRCodeResultPanel?
    private let screenColorPicker = ScreenColorPickerController()
    private var colorToastPanel: NSPanel?
    private var colorToastTask: Task<Void, Never>?
    private var selectionReadTask: Task<Void, Never>?
    private var selectionTranslationReturnApplication: NSRunningApplication?
    private var pendingAutoPasteTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Read this first: the open-application event is only current while
        // launching.
        let launchedAtLogin = Self.launchedAsLoginItem
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApplication = front
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ownPID else { return }
            Task { @MainActor in self?.lastExternalApplication = app }
        }
        let support = model.store?.directory ?? AppIdentity.supportDirectoryURL
        clipboard = ClipboardHistory(directory: support.appendingPathComponent("Clipboard", isDirectory: true))
        SystemPowerExecutor.onFeedback = { [weak self] feedback in
            let tone: StatusToastTone
            let duration: Duration
            switch feedback.tone {
            case .success:
                tone = .success
                duration = .milliseconds(1800)
            case .info:
                tone = .info
                duration = .milliseconds(2200)
            case .warning:
                tone = .warning
                duration = .milliseconds(3200)
            }
            self?.showStatusToast(title: feedback.title, detail: feedback.detail, tone: tone, duration: duration)
        }
        finderActions.onStatusToast = { [weak self] title, detail, isWarning in
            self?.showStatusToast(
                title: title,
                detail: detail,
                tone: isWarning ? .warning : .info,
                duration: .milliseconds(isWarning ? 3200 : 2200)
            )
        }
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
        NSApp.appearance = model.appearanceMode.nsAppearance
        makeMenu()
        didFinishLaunching = true
        model.showWindow = { [weak self] in self?.showWorkspace() }
        model.showEditor = { [weak self] in self?.showEditorWindow() }
        model.showWorkspace = { [weak self] in self?.showWorkspace() }
        model.showFloatingEditor = { [weak self] in self?.showFloatingEditor() }
        model.hideEditor = { [weak self] in self?.hideEditorWindow(releaseContent: true) }
        model.showToolbox = { [weak self] in self?.showToolboxWindow() }
        model.beginSelection = { [weak self] translate in self?.beginSelection(translate: translate) }
        model.beginOCRSelection = { [weak self] in self?.beginSelection(translate: false, recognizeOnly: true) }
        model.beginSilentOCRSelection = { [weak self] in self?.beginSelection(translate: false, recognizeOnly: true, copyToClipboardOnly: true) }
        model.showCaptureOverlay = { [weak self] image, rect in self?.showCaptureOverlay(image: image, rect: rect) }
        model.closeCaptureOverlay = { [weak self] in
            guard let self else { return }
            let editor = self.screenRegionEditor
            let overlay = self.overlayWindow
            self.screenRegionEditor = nil
            self.overlayWindow = nil
            self.preparedCapture = nil
            self.closeQRCodeResult()
            editor?.teardown()
            if let overlay, overlay !== editor?.window {
                overlay.alphaValue = 0
                overlay.orderOut(nil)
                CATransaction.flush()
                DispatchQueue.main.async {
                    overlay.contentView = nil
                }
            }
            self.scheduleMemoryTrim()
        }
        model.pinImage = { [weak self] image, rect in self?.pin(image, at: rect) }
        model.restartApp = { [weak self] in self?.restart() }
        model.beginRecording = { [weak self] format, region in self?.beginRecording(format, region: region) }
        model.saveRecording = { [weak self] in self?.copyLastRecording() }
        model.beginScrollCapture = { [weak self] mode, region in self?.beginScrollCapture(mode, region: region) }
        model.showClipboard = { [weak self] in self?.showClipboardWindow() }
        model.pickClipboardImage = { [weak self] onPick in self?.presentClipboardImagePicker(onPick: onPick) }
        model.showQuickActions = { [weak self] in self?.showQuickActionsWindow() }
        model.showPlugins = { [weak self] in self?.showPluginsTab() }
        model.openPluginByID = { [weak self] id in self?.openPluginWindow(id: id) }
        model.openPluginSettingsByID = { [weak self] id in
            guard let nativeID = NativePluginID(rawValue: id) else { return }
            self?.openNativePluginSettings(nativeID)
        }
        pluginManager.onPluginUninstalled = { [weak self] id in self?.closePluginWindow(id: id) }
        pluginManager.onNativePluginToggled = { [weak self] id, enabled in
            self?.handleNativePluginToggled(id, enabled: enabled)
        }
        model.pickScreenColor = { [weak self] in self?.startScreenColorPicker() }
        model.showQRCodes = { [weak self] payloads in self?.showQRCodeResult(payloads) }
        model.openPreferences = { [weak self] in self?.preferences() }
        model.translateSelection = { [weak self] in self?.translateSelection() }
        model.statusItemPreferencesChanged = { [weak self] in self?.applyStatusItemPreferences() }
        model.menuBarCollapsePreferencesChanged = { [weak self] in self?.applyMenuBarCollapsePreferences() }
        model.dockPreviewPreferencesChanged = { [weak self] in self?.applyDockPreviewPreferences() }
        model.desktopOrganizerPreferencesChanged = { [weak self] in self?.applyDesktopOrganizerPreferences() }
        model.toggleDesktopOrganizerBoard = { [weak self] in self?.desktopOrganizer.toggleBoard() }
        model.organizeDesktopAction = { [weak self] in
            guard let self else { return }
            self.desktopOrganizer.organizeDesktopNow()
            self.model.desktopOrganizerCanUndo = self.desktopOrganizer.canUndoLastOrganize
        }
        model.undoDesktopOrganizeAction = { [weak self] in
            guard let self else { return }
            self.desktopOrganizer.undoLastOrganize()
            self.model.desktopOrganizerCanUndo = self.desktopOrganizer.canUndoLastOrganize
        }
        model.toggleDesktopIconsAction = { [weak self] in
            guard let self else { return }
            self.desktopOrganizer.toggleDesktopIconsVisibility()
            self.model.desktopIconsHidden = self.desktopOrganizer.areIconsHidden
        }
        model.cacheRetentionPreferencesChanged = { [weak self] in self?.pruneExpiredCachesIfNeeded(force: true) }
        model.languageChanged = { [weak self] in self?.refreshLocalization() }
        model.appearanceChanged = { [weak self] in self?.applyAppearance() }
        model.panelPinChanged = { [weak self] in self?.applyPanelPinStates() }
        model.loadStoredAIAPIKey()
        model.publishImage = { [unowned self] image in try self.clipboard.copyImage(image) }
        model.publishImageData = { [unowned self] png in try self.clipboard.copyImage(pngData: png) }
        model.publishText = { [unowned self] text in try self.clipboard.copyText(text) }
        model.didCopyCapture = { [weak self] in self?.restoreCaptureApplication() }
        model.didDiscardCapture = { [weak self] in self?.restoreCaptureApplication() }
        if let directory = model.store?.directory {
            let drafts = RecordingDraftStore(directory: directory.appendingPathComponent("PendingRecordings", isDirectory: true))
            if model.autoCleanHistory {
                drafts.pruneExpired(olderThanDays: model.cacheRetentionDays)
            }
            recordingDraftStore = drafts
            pendingRecordings = drafts.loadAll()
            model.recordingReady = !pendingRecordings.isEmpty
        }
        pruneExpiredCachesIfNeeded(force: true)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if let matchedID = self.matchingRegisteredHotkeyID(for: event) {
                self.dispatchHotkey(id: matchedID)
                return nil
            }
            // In-place screenshot annotation shortcuts (`⌘Z`, `⇧⌘Z`/`⌘Y`, `⌘C`, `⌘S`):
            // intercept directly when the capture overlay is visible and no text editor
            // owns focus so `NSApp.mainMenu` or open style popovers never swallow them.
            if self.screenRegionEditor?.window.isVisible == true || self.overlayWindow?.isVisible == true,
               !(NSApp.keyWindow?.firstResponder is NSText),
               !self.model.isBusy {
                let cmdFlags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if cmdFlags == .command {
                    switch event.keyCode {
                    case 6: // ⌘Z
                        self.model.undo()
                        return nil
                    case 16: // ⌘Y
                        self.model.redo()
                        return nil
                    case 8: // ⌘C
                        if self.screenRegionEditor?.window.isVisible == true {
                            self.model.confirmDraft()
                            return nil
                        }
                    case 1: // ⌘S
                        self.model.exportImage()
                        return nil
                    default:
                        break
                    }
                } else if cmdFlags == [.command, .shift], event.keyCode == 6 { // ⇧⌘Z
                    self.model.redo()
                    return nil
                }
            }
            if event.keyCode == 53, self.finderActions.cancel(in: event.window) { return nil }
            if event.keyCode == 53, self.screenColorPicker.isActive {
                self.screenColorPicker.cancel(notify: true)
                return nil
            }
            if event.keyCode == 53, let target = event.window,
               self.pinnedWindows.contains(where: { $0 === target }) {
                self.closePinnedWindow(target)
                return nil
            }
            if let clipboardWindow = self.clipboardWindow, clipboardWindow.isVisible,
               event.window === clipboardWindow, clipboardWindow.attachedSheet == nil {
                if let textView = clipboardWindow.firstResponder as? NSTextView, textView.hasMarkedText() {
                    return event
                }
                switch event.keyCode {
                case 53: self.closeClipboardWindow(); return nil
                case 125: self.clipboard.moveSelection(1); return nil
                case 126: self.clipboard.moveSelection(-1); return nil
                case 36, 76: self.copySelectedClipboardEntry(); return nil
                case 35 where event.modifierFlags.contains(.command):
                    if let id = self.clipboard.selectedID,
                       let entry = self.clipboard.entries.first(where: { $0.id == id }) {
                        self.clipboard.togglePin(entry)
                    }
                    return nil
                case 51 where event.modifierFlags.contains(.command) && self.clipboard.search.isEmpty:
                    // With text in the search field, Cmd-Delete keeps its
                    // usual meaning and clears the query first.
                    if let id = self.clipboard.selectedID,
                       let entry = self.clipboard.entries.first(where: { $0.id == id }) {
                        self.clipboard.remove(entry)
                    }
                    return nil
                default: return event
                }
            }
            guard event.keyCode == 53 else { return event }
            if self.regionAction != nil {
                self.regionAction?.cancel(); self.regionAction = nil
                self.model.activity = nil
                self.model.discardDraft()
                return nil
            }
            if self.captureController?.isActive == true {
                self.captureController?.cancelByUser()
                return nil
            }
            if self.scrollCapture != nil {
                self.scrollCapture?.cancel()
                return nil
            }
            if event.window === self.recordingWindow {
                if self.recordingAnnotationState?.isDrawingEnabled == true {
                    self.recordingAnnotationState?.exitDrawingMode()
                } else {
                    self.cancelRecording()
                }
                return nil
            }
            if let active = event.window, active === self.editorWindow || active === self.overlayWindow {
                if active.attachedSheet != nil { return event }
                // A text annotation being typed is its own NSTextView (not a
                // field editor): it commits on Esc and must keep the key.
                if let text = active.firstResponder as? NSTextView,
                   text.isFieldEditor || text.hasMarkedText() || NativeImageCanvas.isTextAnnotationEditor(text) { return event }
                self.model.closeEditor()
                return nil
            }
            return event
        }
        let isSilentMemoryReset = ProcessInfo.processInfo.arguments.contains(AppRelauncher.silentRelaunchFlag)
        let savedPasteboardChange: Int?
        if isSilentMemoryReset,
           let storedChange = UserDefaults.standard.object(forKey: ClipboardHistory.silentResetChangeCountKey) as? Int {
            savedPasteboardChange = storedChange
            UserDefaults.standard.removeObject(forKey: ClipboardHistory.silentResetChangeCountKey)
        } else {
            savedPasteboardChange = nil
        }
        setupStatusItem()
        model.refreshLaunchAtLoginState()
        setupHotkeys()
        model.hotkeysChanged = { [weak self] in self?.rebindHotkeys() }
        model.hotkeyCaptureChanged = { [weak self] token, active in self?.setHotkeyCaptureActive(token: token, active: active) }
        model.idleMemoryPreferencesChanged = { [weak self] in
            self?.scheduleMemoryTrim(delay: .seconds(5))
        }
        if clipboard.monitorsSystem {
            clipboard.start(skipInitialCaptureIfUnchangedFrom: savedPasteboardChange)
        }
        syncNativePluginStatesOnLaunch()
        clipboardMonitorsCancellable = clipboard.$monitorsSystem
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                self.pluginManager.syncExternalNativeState(.clipboard, enabled: enabled)
                if enabled {
                    self.clipboard.start()
                } else {
                    self.clipboard.stop()
                }
            }
        finderActions.publishSettings()
        updater.onBeforeRelaunchForUpdate = { [weak self] in
            self?.model.persistCurrent()
            UserDefaults.standard.synchronize()
        }
        updater.onAvailabilityChanged = { [weak self] in
            self?.refreshUpdateMenuItems()
            self?.applyStatusItemPreferences()
        }
        model.autoCheckForUpdatesChanged = { [weak self] enabled in
            guard let self, enabled else { return }
            self.updater.checkForUpdates(silent: true, retryOnFailure: true)
        }
        refreshUpdateMenuItems()
        // LauncherIndex is initialized lazily on first Launcher open so quiet
        // menu-bar launches avoid scanning /Applications and loading ICU Pinyin
        // data until the user actually invokes the Launcher.
        if model.autoCheckForUpdates {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.model.autoCheckForUpdates else { return }
                if isSilentMemoryReset {
                    self.updater.checkForUpdatesIfStale(maxAge: 30 * 60, silent: true)
                } else {
                    self.updater.checkForUpdates(silent: true, retryOnFailure: true)
                }
            }
        }
        // Re-check quietly every 30 minutes using HTTP ETag (304 costs zero
        // GitHub rate limit) so the menu bar red dot appears promptly whenever
        // a newer release is published.
        let recheck = Timer(timeInterval: 30 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.model.autoCheckForUpdates,
                      !self.updater.isBusy else { return }
                self.updater.checkForUpdates(silent: true)
            }
        }
        recheck.tolerance = 2 * 60
        RunLoop.main.add(recheck, forMode: .common)
        updateRecheckTimer = recheck
        wakeUpdateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.model.autoCheckForUpdates else { return }
                self.updater.checkForUpdatesIfStale(maxAge: 10 * 60, silent: true)
            }
        }
        let isDemoLaunch = ProcessInfo.processInfo.arguments.contains("--demo")
        if let request = pendingFinderRequest {
            pendingFinderRequest = nil
            handleFinderRequest(request)
        } else if isDemoLaunch || (!isSilentMemoryReset
                                   && !FinderActionRequest.isFinderLaunch(ProcessInfo.processInfo.arguments)
                                   && !launchedAtLogin
                                   && (model.openMainWindowOnLaunch || !model.showsMenuBarIcon)) {
            showWorkspace()
        }
        if isDemoLaunch {
            model.useDemo()
        }
        let watchdog = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performSilentMemoryResetIfEligible()
            }
        }
        watchdog.tolerance = 15
        RunLoop.main.add(watchdog, forMode: .common)
        idleMemoryWatchdogTimer = watchdog
        scheduleMemoryTrim(delay: .seconds(12))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// macOS opens login items with an open-application event flagged as a
    /// login launch. Like other menu bar utilities, NookBox then starts
    /// quietly instead of opening Preferences on every login.
    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue ==
            OSType(keyAELaunchedAsLogInItem)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let request = urls.lazy.compactMap(FinderActionRequest.init(url:)).first,
              isFinderExtensionSender() else { return }
        if !didFinishLaunching { pendingFinderRequest = request }
        else { handleFinderRequest(request) }
    }

    private func isFinderExtensionSender() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let token = event.attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data,
              let finderExtensionRequirement else { return false }
        var sender: SecCode?
        let attributes = [kSecGuestAttributeAudit: token] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &sender) == errSecSuccess, let sender else {
            return false
        }
        return SecCodeCheckValidity(sender, [], finderExtensionRequirement) == errSecSuccess
    }

    private func handleFinderRequest(_ request: FinderActionRequest) {
        finderActions.handle(request) { try clipboard.copyText($0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if captureController?.isActive == true { return false }
        let activeWindows: [NSWindow?] = [finderActions.window, quickToolWindow, quickActionsWindow, toolboxWindow, clipboardWindow,
                                          selectionTranslationPanel, recordingWindow, scrollPanel,
                                          overlayWindow, editorWindow]
        if let active = activeWindows.compactMap({ $0 }).first(where: { $0.isVisible }) {
            active.makeKeyAndOrderFront(nil)
            return false
        }
        showWorkspace()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        screenColorPicker.cancel(notify: false)
        systemStatus.shutdown()
        closeStatusPanel()
        menuBarCollapse.stop()
        dockPreview.stop()
        desktopOrganizer.stop()
        clipboard.stop()
        pendingAutoPasteTask?.cancel()
        memoryTrimTask?.cancel()
        idleMemoryWatchdogTimer?.invalidate()
        idleMemoryWatchdogTimer = nil
        regionAction?.cancel()
        silentOCRTask?.cancel()
        silentOCRTask = nil
        ocrToast.dismiss()
        captureController?.cancel()
        scrollCapture?.onCancel = nil
        scrollCapture?.cancel()
        if let scrollEscapeHotkey { UnregisterEventHotKey(scrollEscapeHotkey) }
        if let recordingEscapeHotkey { UnregisterEventHotKey(recordingEscapeHotkey) }
        model.persistCurrent()
        hotkeyRecoveryTask?.cancel()
        hotkeyRecoveryTask = nil
        unregisterAllHotkeys()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        removeSelectionTranslationClickMonitors()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        if let wakeUpdateObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeUpdateObserver) }
        for observer in hotkeyObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        hotkeyObservers.removeAll()
        for observer in distributedHotkeyObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        distributedHotkeyObservers.removeAll()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let copying = recordingClipboardTask
        let fileOperation = finderActions.pendingFileOperation
        let recording = recorder
        copying?.cancel()
        regionAction?.cancel()
        guard recording != nil || copying != nil || fileOperation != nil else { return .terminateNow }
        if recording != nil {
            recordingSession?.cancel()
            recordingStartup?.cancel()
            closeRecordingWindows()
        }
        Task {
            await recording?.cancel()
            await copying?.value
            await fileOperation?.value
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshPermissionStatus()
        model.refreshLaunchAtLoginState()
        finderActions.refreshExtensionStatus()
        pruneExpiredCachesIfNeeded()
        if !hotkeyCaptureState.isCapturing && !failedHotkeyIDs.isEmpty {
            retryFailedHotkeys()
        }
    }

    /// Periodically cleans expired screenshot, recording draft, and temp update
    /// caches (3 days by default, customizable). Never deletes preferences or user config.
    private func pruneExpiredCachesIfNeeded(force: Bool = false) {
        let now = Date()
        if !force, let last = lastCachePruneAt, now.timeIntervalSince(last) < 6 * 3600 {
            return
        }
        lastCachePruneAt = now
        guard model.autoCleanHistory else { return }
        model.pruneExpiredHistory(now: now)
        if let drafts = recordingDraftStore {
            drafts.pruneExpired(olderThanDays: model.cacheRetentionDays, now: now)
            pendingRecordings = drafts.loadAll()
            model.recordingReady = !pendingRecordings.isEmpty
        }
        let retentionDays = model.cacheRetentionDays
        Task.detached(priority: .utility) {
            AppUpdater.pruneExpiredTempCaches(olderThanDays: retentionDays, now: now)
        }
    }

    func applicationWillResignActive(_ notification: Notification) {
        forceEndHotkeyCapture()
        teardownQuickToolWindow()
        if selectionTranslationPanel?.isVisible == true,
           CaptureSelectionGeometry.shouldDismissSelectionTranslation(
               isPinned: model.selectionTranslationPinned,
               isCaptureSessionActive: isCaptureSessionActive
           ) {
            closeSelectionTranslation(restorePreviousApp: false)
        }
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible {
            NSColorPanel.shared.close()
        }
        // The user chose where focus goes; don't send it back anywhere later.
        quickToolReturnApplication = nil
        quickToolReturnWindow = nil
        clipboardReturnApplication = nil
        clipboardReturnWindow = nil
        selectionTranslationReturnApplication = nil
        scheduleMemoryTrim()
    }

    func windowDidResignKey(_ notification: Notification) {
        if let settingsWindow = window,
           notification.object as? NSWindow === settingsWindow {
            forceEndHotkeyCapture()
            return
        }
        if let translationPanel = selectionTranslationPanel,
           notification.object as? NSWindow === translationPanel {
            guard CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: model.selectionTranslationPinned,
                isCaptureSessionActive: isCaptureSessionActive
            ) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      let panel = self.selectionTranslationPanel, panel.isVisible,
                      let key = NSApp.keyWindow else { return }
                let insidePanel = Self.window(key, belongsTo: panel)
                let isPopupMenu = key.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
                guard CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                    isPinned: self.model.selectionTranslationPinned,
                    isCaptureSessionActive: self.isCaptureSessionActive,
                    clickedInsidePanel: insidePanel,
                    clickedPopupMenu: isPopupMenu
                ) else { return }
                self.closeSelectionTranslation(restorePreviousApp: false)
            }
            return
        }
        guard let launcher = quickToolWindow, notification.object as? NSWindow === launcher else { return }
        guard CaptureSelectionGeometry.shouldDismissLauncherOnResignKey(
            isPinned: false,
            isCaptureSessionActive: isCaptureSessionActive
        ) else { return }
        // Like Spotlight, an unpinned launcher only lives while it has focus: once
        // another NookBox window takes over (capture, clipboard, toolbox...),
        // close it rather than leave it floating over that feature. Switching
        // apps is handled in applicationWillResignActive.
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  CaptureSelectionGeometry.shouldDismissLauncherOnResignKey(
                      isPinned: false,
                      isCaptureSessionActive: self.isCaptureSessionActive
                  ),
                  let launcher = self.quickToolWindow, launcher.isVisible,
                  let key = NSApp.keyWindow, !Self.window(key, belongsTo: launcher) else { return }
            self.teardownQuickToolWindow()
            self.quickToolReturnApplication = nil
            self.quickToolReturnWindow = nil
            LauncherIndex.shared.scheduleIdleTrim()
            self.scheduleMemoryTrim()
        }
    }

    /// Sheets, popovers and other child windows keep their owner focused.
    private static func window(_ candidate: NSWindow, belongsTo owner: NSWindow) -> Bool {
        var current: NSWindow? = candidate
        while let window = current {
            if window === owner { return true }
            current = window.sheetParent ?? window.parent
        }
        return false
    }

    /// The NookBox window a transient panel hands focus back to: the one the
    /// user was working in when they opened it. Nil when they came from another
    /// app, so focus returns to that app instead.
    private func focusReturnWindow(frontmost: NSRunningApplication?) -> NSWindow? {
        guard frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
              let key = NSApp.keyWindow, key.isVisible else { return nil }
        let transient: [NSWindow?] = [window, quickToolWindow, clipboardWindow, quickActionsWindow]
        return transient.contains { $0 === key } ? nil : key
    }

    private func restoreFocus(to returnWindow: NSWindow?, or application: NSRunningApplication?) {
        if let returnWindow, returnWindow.isVisible {
            returnWindow.makeKeyAndOrderFront(nil)
        } else if let application, application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            NSApp.yieldActivation(to: application)
            application.activate(options: [])
        }
    }

    @objc func showWorkspace() {
        let target = ensureSettingsWindow()
        presentManagedWindow(target, pinned: false)
    }

    private func hideSettingsWindowIfUnpinned() {
        dismissManagedWindow(window)
    }

    private func syncActivationPolicy() {
        let desired: NSApplication.ActivationPolicy = openManagedWindows.isEmpty ? .accessory : .regular
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    private func ensureSettingsWindow() -> NSWindow {
        if let existing = window { return existing }
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "Trove"
        created.toolbar = nil
        created.tabbingMode = .disallowed
        created.titlebarAppearsTransparent = true
        created.titleVisibility = .hidden
        created.titlebarSeparatorStyle = .none
        created.isMovableByWindowBackground = true
        created.appearance = model.appearanceMode.nsAppearance
        created.backgroundColor = Palette.nsWindowBackground
        created.contentMinSize = NSSize(width: 740, height: 540)
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.center()
        created.setFrameAutosaveName("NookBoxSettingsV4")
        applyWindowPinState(created, pinned: false)
        self.window = created
        return created
    }

    private func ensureSettingsWindowContent() {
        let window = ensureSettingsWindow()
        guard window.contentViewController == nil else { return }
        let savedFrame = window.frame
        window.contentViewController = settingsContentController(
            rootView: SettingsView(
                model: model,
                clipboard: clipboard,
                finderActions: finderActions,
                updater: updater,
                systemStatus: systemStatus,
                pluginManager: pluginManager,
                onToggleDesktopIcons: { [weak self] in
                    guard let self else { return }
                    self.desktopOrganizer.toggleDesktopIconsVisibility()
                    self.model.desktopIconsHidden = self.desktopOrganizer.areIconsHidden
                },
                onOpenPlugin: { [weak self] plugin in
                    self?.openPluginWindow(plugin)
                }
            )
        )
        if savedFrame.width >= 740, savedFrame.height >= 540 {
            window.setFrame(savedFrame, display: false)
        }
    }

    private func releaseSettingsWindowContent() {
        guard let window, !window.isVisible, window.attachedSheet == nil else { return }
        window.saveFrame(usingName: "NookBoxSettingsV4")
        window.delegate = nil
        window.contentViewController = nil
        window.orderOut(nil)
        self.window = nil
        scheduleMemoryTrim()
    }

    private func scheduleMemoryTrim(delay: Duration = .seconds(2)) {
        memoryTrimTask?.cancel()
        memoryTrimTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            if self.editorWindow?.isVisible != true,
               self.overlayWindow?.isVisible != true,
               !self.model.isBusy {
                self.model.releaseIdleImageIfSaved()
                if self.model.draftImage == nil, let hiddenEditor = self.editorWindow {
                    hiddenEditor.contentView = nil
                    self.editorWindow = nil
                }
            }
            if self.toolboxWindow?.isVisible != true,
               self.pluginWindows[NativePluginID.pdf.rawValue] == nil {
                PDFImageCodec.clearCache()
            }
            if self.clipboardWindow?.isVisible != true {
                self.clipboard.clearPreviewCache()
            }
            // Pass 1: relieve all registered malloc zones (Default, AttributeGraph, QuartzCore, etc.).
            await Task.detached(priority: .utility) {
                URLCache.shared.removeAllCachedResponses()
                MemoryReclaimer.relieveAllMallocZones()
            }.value

            // Pass 2 (+8s): catch deferred NSWindow / CATransaction / Malloc Large (empty)
            // pages freed after the first runloop/compositor drain completes.
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                URLCache.shared.removeAllCachedResponses()
                MemoryReclaimer.relieveAllMallocZones()
            }.value

            // Pass 3 (+35s -> 45s total idle after window close): only reset if
            // physical footprint still exceeds 45 MB AND the user has not touched
            // keyboard/mouse/trackpad for >= 45s, so a reset can NEVER collide
            // with an active screenshot hotkey press.
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            guard !Task.isCancelled else { return }
            self.memoryTrimTask = nil
            self.performSilentMemoryResetIfEligible()
        }
    }

    private func canPerformSilentMemoryReset() -> Bool {
        guard model.autoResetHighMemoryOnIdle,
              !isRestarting,
              !ProcessInfo.processInfo.arguments.contains("--demo"),
              Bundle.main.bundleURL.pathExtension == "app",
              ContinuousClock.now - launchedAt >= .seconds(15) else {
            return false
        }
        // Never interrupt any visible window, floating panel, popover, sheet, or pinned image.
        guard openManagedWindows.isEmpty,
              window?.isVisible != true,
              window?.attachedSheet == nil,
              editorWindow?.isVisible != true,
              model.draftImage == nil,
              !model.isBusy,
              model.activity == nil,
              toolboxWindow?.isVisible != true,
              clipboardWindow?.isVisible != true,
              clipboardImagePickHandler == nil,
              quickActionsWindow?.isVisible != true,
              quickToolWindow?.isVisible != true,
              statusPanel?.isVisible != true,
              selectionTranslationPanel?.isVisible != true,
              qrCodePanel?.isVisible != true,
              overlayWindow?.isVisible != true,
              screenRegionEditor == nil,
              pluginWindows.values.allSatisfy({ !$0.isVisible }),
              pinnedWindows.isEmpty,
              finderActions.window?.isVisible != true,
              finderActions.pendingFileOperation == nil,
              !desktopOrganizer.isBoardVisible,
              !dockPreview.isPreviewVisible,
              colorToastPanel?.isVisible != true else {
            return false
        }
        // Never interrupt active captures, recordings, keep-awake assertions, or background jobs.
        guard captureController?.isActive != true,
              recorder == nil,
              recordingStartup == nil,
              recordingSession == nil,
              recordingClipboardTask == nil,
              recordingWindow?.isVisible != true,
              scrollCapture == nil,
              scrollPanel?.isVisible != true,
              !screenColorPicker.isActive,
              regionAction == nil,
              silentOCRTask == nil,
              selectionReadTask == nil,
              pendingAutoPasteTask == nil,
              !hotkeyCaptureState.isCapturing,
              !updater.isBusy,
              !systemStatus.isKeepAwakeActive,
              !systemStatus.isCleaning,
              !systemStatus.isOptimizingMemory,
              !systemStatus.isApplyingFanMode,
              !systemStatus.isUpdatingWiFi,
              !systemStatus.isUpdatingBluetooth,
              !systemStatus.isUpdatingLidSleep,
              !clipboard.hasActiveCaptureInFlight else {
            return false
        }
        // Require genuine user HID inactivity (>= 45s without keyboard/mouse/trackpad
        // input) so silent reset never fires while the user is actively working or
        // about to press a screenshot shortcut.
        let hidIdleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)
        guard hidIdleSeconds >= 45.0 else {
            return false
        }
        return MemoryReclaimer.currentPhysicalFootprintBytes() > MemoryReclaimer.defaultIdleResetThresholdBytes
    }

    private func performSilentMemoryResetIfEligible() {
        guard canPerformSilentMemoryReset() else { return }
        isRestarting = true
        model.persistCurrent()
        UserDefaults.standard.set(NSPasteboard.general.changeCount, forKey: ClipboardHistory.silentResetChangeCountKey)
        UserDefaults.standard.synchronize()
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        do {
            try AppRelauncher.startSilent(
                bundleURL: Bundle.main.bundleURL,
                parentPID: ProcessInfo.processInfo.processIdentifier
            )
            NSApp.terminate(nil)
        } catch {
            isRestarting = false
        }
    }

    private func teardownClosedTransientWindow(_ target: NSWindow) {
        if target === window {
            releaseSettingsWindowContent()
        } else if target === toolboxWindow {
            ToolboxPanel.dismissColorPanelIfVisible()
            PDFImageCodec.clearCache()
            toolboxWindow?.delegate = nil
            toolboxWindow?.contentView = nil
            toolboxWindow = nil
            scheduleMemoryTrim()
        } else if target === clipboardWindow {
            clipboardImagePickHandler = nil
            clipboard.isImagePickerMode = false
            clipboardWindow?.delegate = nil
            clipboardWindow?.contentView = nil
            clipboardWindow = nil
            clipboard.clearPreviewCache()
            scheduleMemoryTrim()
        } else if target === quickActionsWindow {
            quickActionsWindow?.delegate = nil
            quickActionsWindow?.contentView = nil
            quickActionsWindow = nil
            scheduleMemoryTrim()
        }
    }

    private func presentManagedWindow(_ target: NSWindow, pinned: Bool) {
        if target !== statusPanel {
            closeStatusPanel()
        }
        if target === window {
            ensureSettingsWindowContent()
        }
        let policyChanged = openManagedWindows.isEmpty && NSApp.activationPolicy() != .regular
        openManagedWindows.insert(ObjectIdentifier(target))
        syncActivationPolicy()
        applyWindowPinState(target, pinned: pinned)
        target.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if policyChanged {
            DispatchQueue.main.async { [weak target] in
                target?.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func dismissManagedWindow(_ target: NSWindow?) {
        guard let target else { return }
        target.orderOut(nil)
        openManagedWindows.remove(ObjectIdentifier(target))
        syncActivationPolicy()
        teardownClosedTransientWindow(target)
    }

    private func settingsContentController<Content: View>(rootView: Content) -> NSViewController {
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        hosting.sceneBridgingOptions = []

        let container = NSViewController()
        container.view = NSView(frame: NSRect(x: 0, y: 0, width: 920, height: 640))
        container.addChild(hosting)
        hosting.view.frame = container.view.bounds
        hosting.view.autoresizingMask = [.width, .height]
        container.view.addSubview(hosting.view)
        return container
    }

    private func applyAppearance() {
        let appearance = model.appearanceMode.nsAppearance
        NSApp.appearance = appearance
        for candidate in [window, editorWindow, toolboxWindow, clipboardWindow, quickActionsWindow] + Array(pluginWindows.values) {
            candidate?.appearance = appearance
            candidate?.backgroundColor = Palette.nsWindowBackground
        }
        quickToolWindow?.appearance = appearance
        selectionTranslationPanel?.appearance = appearance
        qrCodePanel?.appearance = appearance
        overlayWindow?.appearance = appearance
        statusPanel?.appearance = appearance
        if let hosting = statusPanelHosting {
            hosting.rootView = makeSystemStatusPopoverView()
        }
        applyStatusItemPreferences()
    }

    private func applyPanelPinState(_ panel: NSPanel?, pinned: Bool) {
        guard let panel else { return }
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = pinned
        panel.level = pinned ? .floating : .normal
        panel.collectionBehavior = pinned ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace]
    }

    /// While the fullscreen screenshot overlay is visible (`.screenSaver` level),
    /// float the QR result popover one level above it so it is never hidden behind
    /// the capture canvas; otherwise respect the user's normal pin preference.
    private func applyQRCodePanelLevel(_ panel: NSPanel?) {
        guard let panel else { return }
        if overlayWindow?.isVisible == true {
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            applyPanelPinState(panel, pinned: false)
        }
    }

    private func applyQuickToolPinState(_ panel: NSPanel?, pinned: Bool) {
        guard let panel else { return }
        panel.hidesOnDeactivate = !pinned
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    private func applyWindowPinState(_ target: NSWindow?, pinned: Bool) {
        guard let target else { return }
        target.level = pinned ? .floating : .normal
        target.collectionBehavior = pinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.managed]
    }

    private func applyPanelPinStates() {
        applyWindowPinState(clipboardWindow, pinned: false)
        applyWindowPinState(quickActionsWindow, pinned: false)
        applyWindowPinState(toolboxWindow, pinned: false)
        applyPanelPinState(selectionTranslationPanel, pinned: model.selectionTranslationPinned)
        applyQRCodePanelLevel(qrCodePanel)
        applyQuickToolPinState(quickToolWindow, pinned: false)
        applyWindowPinState(editorWindow, pinned: false)
        applyWindowPinState(window, pinned: false)
    }

    @objc func capture() { model.capture() }
    @objc func ocrCapture() { model.captureForOCR() }
    @objc func translateCapture() { model.capture(translate: true) }
    @objc private func translateClipboard() { model.translateClipboard() }
    @objc private func translateSelection() {
        guard SelectedTextReader.isTrusted else {
            requestSelectionAccess(for: "划词翻译")
            return
        }
        guard selectionReadTask == nil else { return }
        guard !IsSecureEventInputEnabled() else { showNoSelectedText(); return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == ownPID, let view = NSApp.keyWindow?.firstResponder as? NSTextView,
           !(view.delegate is NSSecureTextField), view.selectedRange().length > 0,
           let text = SelectedTextReader.normalized((view.string as NSString).substring(with: view.selectedRange())) {
            presentSelectionTranslation(.init(text: text, bounds: nil), from: nil)
            return
        }
        guard let source = captureTargetApplication(), !source.isTerminated else { showNoSelectedText(); return }
        let pid = source.processIdentifier
        selectionReadTask = Task { [weak self] in
            guard let self else { return }
            defer { selectionReadTask = nil }
            let read = await Task.detached(priority: .userInitiated) { SelectedTextReader.read(applicationPID: pid) }.value
            let currentPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard currentPID == pid || (front?.processIdentifier == ownPID && currentPID == ownPID) else { return }
            switch read {
            case .selected(let selection):
                presentSelectionTranslation(selection, from: source)
                return
            case .tryCopy:
                if currentPID == ownPID {
                    guard source.activate(options: []) else { showNoSelectedText(); return }
                    for _ in 0..<15 where NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID {
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
                let stillFocused = { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
                await SelectedTextReader.waitForModifiersToRelease()
                guard stillFocused() else { return }
                let text = await clipboard.textFromSelectionCopy(sourceID: source.bundleIdentifier, stillFocused: stillFocused) { attempt in
                    SelectedTextReader.requestCopy(in: pid, attempt: attempt)
                }
                guard stillFocused() else { return }
                if let text {
                    presentSelectionTranslation(.init(text: text, bounds: nil), from: source)
                    return
                }
                if clipboard.lastSelectionReadTimedOut {
                    showSelectionCopyTimeout()
                    return
                }
            case .unavailable: break
            }
            showNoSelectedText()
        }
    }

    private func showSelectionCopyTimeout() {
        showStatusToast(
            title: L("剪贴板响应超时"),
            detail: L("当前应用或远程桌面可能禁止复制，可改用「截图翻译」或「OCR 识别」。"),
            tone: .warning,
            duration: .milliseconds(3000)
        )
    }

    private func showNoSelectedText() {
        showStatusToast(
            title: L("没有读取到选中的文字"),
            detail: L("当前应用未提供可读取的选区，可复制后使用「翻译剪贴板」。"),
            tone: .info,
            duration: .milliseconds(2600)
        )
    }

    private func presentSelectionTranslation(_ selection: SelectedTextSelection, from source: NSRunningApplication?) {
        dismissActiveCaptureForPanel()
        closeSelectionTranslation(restorePreviousApp: false)
        selectionTranslationReturnApplication = source

        let panel = SelectionTranslationPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: SelectionTranslationLayout.width,
                height: SelectionTranslationLayout.height
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.delegate = self
        applyPanelPinState(panel, pinned: model.selectionTranslationPinned)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = model.appearanceMode.nsAppearance
        panel.contentView = QRCodeHostingView(rootView: SelectionTranslationView(
            model: model,
            text: selection.text,
            onClose: { [weak self] in self?.closeSelectionTranslation() }
        ).environment(\.locale, model.appLanguage.locale))
        panel.onEscape = { [weak self] in self?.closeSelectionTranslation() }
        positionSelectionTranslation(panel, relativeTo: selection.bounds)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        selectionTranslationPanel = panel
        installSelectionTranslationClickMonitors(for: panel)
    }

    private func installSelectionTranslationClickMonitors(for panel: SelectionTranslationPanel) {
        removeSelectionTranslationClickMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        selectionTranslationGlobalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel,
                      self.selectionTranslationPanel === panel,
                      panel.isVisible else { return }
                let insidePanel = panel.frame.contains(NSEvent.mouseLocation)
                guard CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                    isPinned: self.model.selectionTranslationPinned,
                    isCaptureSessionActive: self.isCaptureSessionActive,
                    clickedInsidePanel: insidePanel
                ) else { return }
                self.closeSelectionTranslation(restorePreviousApp: false)
            }
        }
        selectionTranslationLocalClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak panel] event in
            guard let self, let panel,
                  self.selectionTranslationPanel === panel,
                  panel.isVisible else { return event }
            let targetWindow = event.window
            let insidePanel = targetWindow.map { $0 === panel || Self.window($0, belongsTo: panel) } ?? false
            let isPopupMenu = (targetWindow?.level.rawValue ?? 0) >= NSWindow.Level.popUpMenu.rawValue
            if CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: self.model.selectionTranslationPinned,
                isCaptureSessionActive: self.isCaptureSessionActive,
                clickedInsidePanel: insidePanel,
                clickedPopupMenu: isPopupMenu
            ) {
                self.closeSelectionTranslation(restorePreviousApp: false)
            }
            return event
        }
    }

    private func removeSelectionTranslationClickMonitors() {
        if let monitor = selectionTranslationGlobalClickMonitor {
            NSEvent.removeMonitor(monitor)
            selectionTranslationGlobalClickMonitor = nil
        }
        if let monitor = selectionTranslationLocalClickMonitor {
            NSEvent.removeMonitor(monitor)
            selectionTranslationLocalClickMonitor = nil
        }
    }

    private func positionSelectionTranslation(_ panel: NSPanel, relativeTo accessibilityBounds: CGRect?) {
        let mouse = NSEvent.mouseLocation
        let anchor = accessibilityBounds.map { rect -> CGRect in
            let primaryTop = NSScreen.screens.first?.frame.maxY ?? rect.maxY
            return CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
        }
        let referencePoint = anchor.map { NSPoint(x: $0.midX, y: $0.midY) } ?? mouse
        let screen = NSScreen.screens.first(where: { $0.frame.contains(referencePoint) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        var x = (anchor?.minX ?? mouse.x) - 12
        var y = (anchor?.minY ?? mouse.y) - size.height - 10
        if let anchor, y < visible.minY + 8 {
            y = anchor.maxY + 10
        }
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func closeSelectionTranslation(restorePreviousApp: Bool = true) {
        removeSelectionTranslationClickMonitors()
        selectionTranslationPanel?.delegate = nil
        selectionTranslationPanel?.orderOut(nil)
        selectionTranslationPanel?.contentView = nil
        selectionTranslationPanel = nil
        if restorePreviousApp,
           let app = selectionTranslationReturnApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            app.activate(options: [])
        }
        selectionTranslationReturnApplication = nil
        scheduleMemoryTrim()
    }

    /// The QR codes found in a screenshot. A link opens in the default
    /// browser when clicked; the window itself never opens anything.
    private func showQRCodeResult(_ payloads: [String]) {
        closeQRCodeResult()
        guard !payloads.isEmpty else { return }
        let panel = QRCodeResultPanel(
            contentRect: NSRect(x: 0, y: 0, width: QRCodeResultLayout.width, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        applyQRCodePanelLevel(panel)
        panel.appearance = model.appearanceMode.nsAppearance
        panel.contentView = QRCodeHostingView(rootView: QRCodeResultView(
            model: model,
            payloads: payloads,
            onClose: { [weak self] in self?.closeQRCodeResult() },
            onCopy: { [weak self] payload in
                guard let self else { return }
                do {
                    try self.clipboard.copyText(payload, successMessage: "已复制二维码内容")
                } catch {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(payload, forType: .string)
                }
                self.closeQRCodeResult()
                self.closeActiveCaptureAfterQRCodeAction(restoreFocus: true)
                self.showCopyConfirmationToast(title: L("复制成功"), detail: String(payload.prefix(48)))
            },
            onOpenLink: { [weak self] link in
                guard let self else { return }
                self.closeQRCodeResult()
                self.closeActiveCaptureAfterQRCodeAction(restoreFocus: false)
                NSWorkspace.shared.open(link)
            }
        ).environment(\.locale, model.appLanguage.locale))
        panel.onEscape = { [weak self] in self?.closeQRCodeResult() }

        let size = panel.contentView?.fittingSize ?? NSSize(width: QRCodeResultLayout.width, height: 200)
        let mouse = NSEvent.mouseLocation
        let selectionRect: CGRect?
        let toolbarRect: CGRect?
        let screen: NSScreen?
        if let editor = screenRegionEditor, editor.window.isVisible {
            selectionRect = editor.selectionScreenRect
            toolbarRect = editor.toolbarScreenRect
            screen = editor.targetScreen
        } else if let overlay = overlayWindow, overlay.isVisible {
            selectionRect = overlay.frame
            toolbarRect = nil
            screen = overlay.screen ?? NSScreen.screens.first { $0.frame.intersects(overlay.frame) } ?? NSScreen.main
        } else {
            selectionRect = nil
            toolbarRect = nil
            screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        }
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CaptureSelectionGeometry.qrResultOrigin(
            panelSize: size,
            selection: selectionRect,
            toolbar: toolbarRect,
            visible: visible,
            mouse: mouse
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        qrCodePanel = panel
    }

    private func closeQRCodeResult() {
        qrCodePanel?.orderOut(nil)
        qrCodePanel?.contentView = nil
        qrCodePanel = nil
    }

    private func closeActiveCaptureAfterQRCodeAction(restoreFocus: Bool) {
        if screenRegionEditor?.window.isVisible == true || overlayWindow?.isVisible == true || model.draftImage != nil {
            model.discardDraft(restoreFocus: restoreFocus)
        }
    }

    @objc private func showQuickToolWindow() {
        let mouseScreen = LauncherWindowGeometry.screen(
            containing: NSEvent.mouseLocation,
            in: NSScreen.screens
        )
        if let existing = quickToolWindow, existing.isVisible, NSApp.isActive, existing.isKeyWindow {
            if let mouseScreen, existing.screen?.frame != mouseScreen.frame {
                positionQuickToolWindowAtTop(existing, on: mouseScreen)
                existing.makeKeyAndOrderFront(nil)
                return
            }
            closeQuickToolWindow()
            return
        }
        pendingAutoPasteTask?.cancel()
        LauncherIndex.shared.loadIfNeeded()
        dismissActiveCaptureForPanel()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        quickToolReturnApplication = front?.processIdentifier == ownPID ? lastExternalApplication : front
        quickToolReturnWindow = focusReturnWindow(frontmost: front)
        if let existing = quickToolWindow, existing.isVisible {
            LauncherIndex.shared.refreshApplicationsIfNeeded()
            applyQuickToolPinState(existing, pinned: false)
            if let mouseScreen, existing.screen?.frame != mouseScreen.frame {
                positionQuickToolWindowAtTop(existing, on: mouseScreen)
            }
            existing.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        hideSettingsWindowIfUnpinned()

        let panel: QuickToolPanel
        if let existing = quickToolWindow as? QuickToolPanel {
            panel = existing
        } else {
            let created = QuickToolPanel(
                contentRect: NSRect(x: 0, y: 0,
                                    width: QuickToolView.panelWidth,
                                    height: QuickToolView.collapsedHeight),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            created.title = "Trove · \(L("启动台"))"
            created.isReleasedWhenClosed = false
            created.isMovableByWindowBackground = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.appearance = model.appearanceMode.nsAppearance
            created.delegate = self
            created.onEscape = { [weak self] in
                self?.closeQuickToolWindow(restoringFocus: true)
            }
            created.onUserDragged = { [weak self] movedFrame in
                self?.quickToolTopEdge = movedFrame.maxY
                LauncherWindowGeometry.saveAnchor(for: movedFrame)
            }
            quickToolWindow = created
            panel = created
        }

        quickToolPendingHeight = nil
        applyQuickToolPinState(panel, pinned: false)
        positionQuickToolWindowAtTop(
            panel,
            on: mouseScreen,
            targetSize: NSSize(width: QuickToolView.panelWidth,
                               height: QuickToolView.collapsedHeight)
        )
        panel.contentView = NSHostingView(rootView: QuickToolView(
            model: model,
            onInsert: { [weak self] text in self?.insertLauncherText(text) ?? "应用已退出，无法复制。" },
            onClose: { [weak self] restoreFocus in self?.closeQuickToolWindow(restoringFocus: restoreFocus) },
            onHeightChange: { [weak self] height in
                Task { @MainActor in
                    self?.resizeQuickToolWindow(to: height)
                }
            }
        ).environment(\.locale, model.appLanguage.locale))
        // Order the panel onto the cursor's display before activating so macOS
        // with separate Spaces keeps focus on that monitor instead of primary.
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        hideSettingsWindowIfUnpinned()
    }

    @objc private func showToolboxWindow() {
        dismissActiveCaptureForPanel()
        hideSettingsWindowIfUnpinned()
        let panel: NSWindow
        if let existing = toolboxWindow {
            panel = existing
        } else {
            let created = ToolboxPanel(
                contentRect: NSRect(x: 0, y: 0, width: 980, height: 650),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            created.title = "Trove · \(L("工具箱"))"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.titlebarSeparatorStyle = .none
            created.isReleasedWhenClosed = false
            created.isMovableByWindowBackground = true
            created.delegate = self
            created.appearance = model.appearanceMode.nsAppearance
            created.backgroundColor = Palette.nsWindowBackground
            created.minSize = NSSize(width: 760, height: 500)
            created.contentView = NSHostingView(
                rootView: ToolboxView(
                    model: model,
                    pluginManager: pluginManager,
                    onCopySuccess: { [weak created] in
                        created?.close()
                    }
                )
                    .environment(\.locale, model.appLanguage.locale)
            )
            created.center()
            toolboxWindow = created
            panel = created
        }
        presentManagedWindow(panel, pinned: false)
    }

    private func positionQuickToolWindowAtTop(_ panel: NSPanel,
                                              on targetScreen: NSScreen? = nil,
                                              targetSize: NSSize? = nil) {
        let screen = targetScreen
            ?? LauncherWindowGeometry.screen(containing: NSEvent.mouseLocation, in: NSScreen.screens)
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let allVisible = NSScreen.screens.map(\.visibleFrame)
        let placement = LauncherWindowGeometry.initialFrame(
            size: targetSize ?? panel.frame.size,
            defaultVisibleFrame: visible,
            allVisibleFrames: allVisible.isEmpty ? [visible] : allVisible,
            savedAnchor: LauncherWindowGeometry.storedAnchor()
        )
        quickToolTopEdge = placement.topEdge
        panel.setFrame(placement.frame, display: true)
    }

    private func resizeQuickToolWindow(to contentHeight: CGFloat) {
        quickToolPendingHeight = contentHeight
        guard !quickToolResizeScheduled else { return }
        quickToolResizeScheduled = true
        // Coalesce the height updates SwiftUI emits during a single layout pass
        // so the panel resizes once instead of flickering between heights.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.quickToolResizeScheduled = false
            guard let height = self.quickToolPendingHeight else { return }
            self.quickToolPendingHeight = nil
            self.applyQuickToolWindowHeight(height)
        }
    }

    private func applyQuickToolWindowHeight(_ contentHeight: CGFloat) {
        guard let panel = quickToolWindow else { return }
        let targetSize = NSSize(
            width: QuickToolView.panelWidth,
            height: max(contentHeight, QuickToolView.collapsedHeight)
        )
        guard abs(panel.frame.width - targetSize.width) > 0.5 ||
              abs(panel.frame.height - targetSize.height) > 0.5 else { return }
        // Keep the top edge pinned; animated resizes stacked on fast typing made
        // the launcher visibly bounce up and down.
        if let expectedTop = quickToolTopEdge, abs(panel.frame.maxY - expectedTop) > 1 {
            // The user dragged the panel; follow its new position from now on.
            quickToolTopEdge = panel.frame.maxY
        }
        let top = quickToolTopEdge ?? panel.frame.maxY
        let screenVisible = (LauncherWindowGeometry.screen(
            containing: CGPoint(x: panel.frame.midX, y: top - 20),
            in: NSScreen.screens
        )
            ?? panel.screen ?? NSScreen.main)?.visibleFrame
        let targetFrame = LauncherWindowGeometry.resizedFrame(
            currentFrame: panel.frame,
            targetSize: targetSize,
            pinnedTopEdge: top,
            visibleFrame: screenVisible
        )
        panel.setFrame(targetFrame, display: true)
    }

    private func teardownQuickToolWindow() {
        guard let panel = quickToolWindow else { return }
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
        quickToolWindow = nil
    }

    private func closeQuickToolWindow(restoringFocus: Bool = true) {
        let returnWindow = quickToolReturnWindow
        let returnApplication = quickToolReturnApplication
        quickToolReturnApplication = nil
        quickToolReturnWindow = nil
        if restoringFocus { restoreFocus(to: returnWindow, or: returnApplication) }
        teardownQuickToolWindow()
        LauncherIndex.shared.scheduleIdleTrim()
        hideSettingsWindowIfUnpinned()
        scheduleMemoryTrim()
    }

    /// Copies a launcher result and pastes it where the user was typing. The
    /// app that owned the caret is reactivated first, because the launcher
    /// panel took key focus while it was open.
    private func insertLauncherText(_ text: String) -> String? {
        do {
            try clipboard.copyText(text, successMessage: "已复制：\(String(text.prefix(60)))")
        } catch {
            return error.localizedDescription
        }
        let returnWindow = quickToolReturnWindow
        let returnApplication = quickToolReturnApplication
        closeQuickToolWindow(restoringFocus: true)
        pasteAfterReturningFocus(
            source: "launcher",
            returnWindow: returnWindow,
            returnApplication: returnApplication
        )
        return nil
    }

    /// Pastes the current pasteboard content into whichever window held the
    /// user's caret before a transient panel (launcher or clipboard) opened.
    /// Falls back to keeping the value on the pasteboard when Accessibility
    /// permission is unavailable or secure input is active.
    private func pasteAfterReturningFocus(
        source: String,
        returnWindow: NSWindow?,
        returnApplication: NSRunningApplication?
    ) {
        pendingAutoPasteTask?.cancel()
        if let returnWindow, returnWindow.isVisible {
            pendingAutoPasteTask = Task { @MainActor [weak returnWindow] in
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard !Task.isCancelled, let returnWindow, returnWindow.isKeyWindow,
                      !IsSecureEventInputEnabled(),
                      let textView = returnWindow.firstResponder as? NSTextView,
                      textView.isEditable,
                      !(textView.delegate is NSSecureTextField),
                      textView.accessibilitySubrole() != .secureTextField else {
                    return
                }
                textView.paste(nil)
            }
            return
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let target = returnApplication,
              target.processIdentifier != ownPID,
              !target.isTerminated else {
            return
        }
        let pid = target.processIdentifier
        SelectedTextReader.diagnose("\(source) insert -> pid \(pid) (\(target.localizedName ?? "?")) trusted=\(SelectedTextReader.isTrusted)")
        pendingAutoPasteTask = Task { @MainActor in
            for _ in 0..<40 {
                guard !Task.isCancelled else { return }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
                NSApp.yieldActivation(to: target)
                target.activate(options: [])
                do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            }
            guard !Task.isCancelled,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                SelectedTextReader.diagnose("\(source) pid \(pid) never became frontmost; skip paste")
                return
            }
            guard SelectedTextReader.isTrusted else {
                SelectedTextReader.diagnose("\(source) pid \(pid) not trusted for accessibility; skip paste")
                return
            }
            guard !IsSecureEventInputEnabled() else {
                SelectedTextReader.diagnose("\(source) pid \(pid) secure input active; skip paste")
                return
            }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard !Task.isCancelled,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                SelectedTextReader.diagnose("\(source) pid \(pid) lost focus before paste; skip")
                return
            }
            _ = SelectedTextReader.requestPaste(in: pid)
        }
    }

    private func requestSelectionAccess(for feature: String) {
        let alert = NSAlert()
        alert.messageText = "\(feature)需要辅助功能权限"
        alert.informativeText = "Trove 只读取当前应用中被选中的文字，不记录其他输入内容。请在随后的系统提示中点击「打开系统设置」并允许 Trove。"
        alert.addButton(withTitle: "去授权")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        PermissionDragCompanionController.shared.arm(for: .accessibility)
        _ = SelectedTextReader.requestAccess()
    }

    @objc func importImage() {
        closeStatusPanel()
        model.importImage()
    }
    @objc func pasteImage() {
        closeStatusPanel()
        if !model.pasteImage() && !model.isBusy {
            showCopyConfirmationToast(title: L("剪贴板中没有图片"), detail: L("请先复制一张图片后重试"))
        }
    }
    @objc func preferences() { showWorkspace(); model.showsSettings = true }
    @objc func newText() { model.newText() }
    @objc func showTextTranslation() { model.startTextTranslation() }
    @objc func exportImage() { model.exportImage() }
    @objc func undoMark() { model.undo() }
    @objc func redoMark() { model.redo() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func recordVideo() { model.record(.video) }
    @objc func recordGIF() { model.record(.gif) }
    @objc func scrollAutomatic() { model.captureScrolling(.automatic) }
    @objc func scrollManual() { model.captureScrolling(.manual) }

    private func dismissActiveCaptureForPanel() {
        screenColorPicker.cancel(notify: false)
        regionAction?.cancel()
        regionAction = nil
        // Opening a NookBox panel intentionally takes focus; do not bounce
        // activation back to the previous external app while tearing down.
        captureReturnApplication = nil
        captureReturnOwnWindow = nil
        if captureController?.isActive == true { captureController?.cancelByUser() }
        if overlayWindow?.isVisible == true || model.draftImage != nil {
            model.closeEditor()
        }
    }

    @objc private func showClipboardWindow() {
        if captureController?.isActive == true || overlayWindow?.isVisible == true {
            dismissActiveCaptureForPanel()
            presentClipboardWindow(section: .history)
            return
        }
        if clipboardWindow?.isVisible == true, NSApp.isActive, clipboardWindow?.isKeyWindow == true {
            closeClipboardWindow()
            return
        }
        presentClipboardWindow(section: .history)
    }

    private func presentClipboardWindow(section: ClipboardSection) {
        presentClipboardWindow(section: section, initialFilter: nil, imagePickerMode: false)
    }

    private func presentClipboardImagePicker(onPick: @escaping (NSImage, String?) -> Void) {
        clipboardImagePickHandler = onPick
        presentClipboardWindow(section: .history, initialFilter: .image, imagePickerMode: true)
    }

    private func presentClipboardWindow(
        section: ClipboardSection,
        initialFilter: ClipboardEntry.Kind?,
        imagePickerMode: Bool
    ) {
        dismissActiveCaptureForPanel()
        pendingAutoPasteTask?.cancel()
        if !imagePickerMode {
            clipboardImagePickHandler = nil
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        clipboardReturnApplication = front?.processIdentifier == ownPID
            ? (quickToolReturnApplication ?? lastExternalApplication)
            : front
        clipboardReturnWindow = focusReturnWindow(frontmost: front) ?? quickToolReturnWindow
        if let existing = clipboardWindow, existing.isVisible {
            if section == .tools {
                clipboard.prepareForTools()
            } else {
                clipboard.prepareForDisplay(initialFilter: initialFilter, imagePickerMode: imagePickerMode)
            }
            presentManagedWindow(existing, pinned: false)
            return
        }
        hideSettingsWindowIfUnpinned()
        if section == .tools { clipboard.prepareForTools() }
        else { clipboard.prepareForDisplay(initialFilter: initialFilter, imagePickerMode: imagePickerMode) }
        if clipboardWindow == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 650),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            panel.title = "Trove · \(L("剪贴板"))"
            panel.minSize = NSSize(width: 420, height: 400)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.appearance = model.appearanceMode.nsAppearance
            panel.backgroundColor = Palette.nsWindowBackground
            panel.contentView = NSHostingView(rootView: ClipboardPanelView(model: model, history: clipboard,
                onCopy: { [weak self] entry in self?.copyClipboardEntry(entry) },
                onClose: { [weak self] in self?.closeClipboardWindow() })
                .environment(\.locale, model.appLanguage.locale))
            panel.center()
            clipboardWindow = panel
        }
        if let panel = clipboardWindow {
            presentManagedWindow(panel, pinned: false)
        }
        hideSettingsWindowIfUnpinned()
    }

    @objc private func showQuickActionsWindow() {
        if quickActionsWindow?.isVisible == true, NSApp.isActive, quickActionsWindow?.isKeyWindow == true {
            dismissManagedWindow(quickActionsWindow)
            return
        }
        dismissActiveCaptureForPanel()
        let panel: NSWindow
        if let existing = quickActionsWindow {
            panel = existing
        } else {
            let created = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            created.title = "Trove · \(L("快捷操作"))"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isReleasedWhenClosed = false
            created.isMovableByWindowBackground = true
            created.delegate = self
            created.appearance = model.appearanceMode.nsAppearance
            created.backgroundColor = Palette.nsWindowBackground
            created.minSize = NSSize(width: 460, height: 440)
            created.contentView = NSHostingView(rootView: QuickActionsView(
                model: model,
                onCopyText: { [weak self] text in self?.copyGeneratedText(text) },
                onClose: { [weak self] in self?.dismissManagedWindow(self?.quickActionsWindow) }
            ).environment(\.locale, model.appLanguage.locale))
            created.center()
            quickActionsWindow = created
            panel = created
        }
        hideSettingsWindowIfUnpinned()
        presentManagedWindow(panel, pinned: false)
    }

    private func copySelectedClipboardEntry() {
        guard let entry = clipboard.filteredEntries.first(where: { $0.id == clipboard.selectedID }) ?? clipboard.filteredEntries.first else { return }
        copyClipboardEntry(entry)
    }

    private func copyClipboardEntry(_ entry: ClipboardEntry) {
        if let pickHandler = clipboardImagePickHandler {
            if let (image, name) = clipboard.loadImage(for: entry) {
                clipboardImagePickHandler = nil
                clipboard.isImagePickerMode = false
                clipboardWindow?.orderOut(nil)
                pickHandler(image, name)
                closeClipboardWindow()
            } else {
                clipboard.report(L("请选择图片类型的剪贴板内容"))
            }
            return
        }
        let returnWindow = clipboardReturnWindow
        let returnApplication = clipboardReturnApplication
        do {
            try clipboard.copy(entry)
        } catch {
            clipboard.reportCopyError(error)
            return
        }
        // Order out synchronously so double-click / Enter feels instant even
        // before AppKit finishes reactivating the destination application.
        clipboardWindow?.orderOut(nil)
        closeClipboardWindow()
        pasteAfterReturningFocus(
            source: "clipboard",
            returnWindow: returnWindow,
            returnApplication: returnApplication
        )
    }

    private func copyGeneratedText(_ text: String) {
        do {
            try clipboard.copyText(text, successMessage: "已复制：\(String(text.prefix(48)))")
            showCopyConfirmationToast(title: L("复制成功"), detail: String(text.prefix(48)))
        } catch {
            clipboard.reportCopyError(error)
        }
    }

    private func closeClipboardWindow() {
        clipboardImagePickHandler = nil
        clipboard.isImagePickerMode = false
        let returnWindow = clipboardReturnWindow
        let returnApplication = clipboardReturnApplication
        clipboardReturnApplication = nil
        clipboardReturnWindow = nil
        // Opened from a NookBox window (toolbox, editor...): go back there so a
        // paste lands where the user was working, not in the last other app.
        restoreFocus(to: returnWindow, or: returnApplication)
        dismissManagedWindow(clipboardWindow)
        hideSettingsWindowIfUnpinned()
    }

    private func restoreCaptureApplication() {
        guard let target = captureReturnApplication, !target.isTerminated,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            if let ownWindow = captureReturnOwnWindow, ownWindow.isVisible {
                ownWindow.makeKeyAndOrderFront(nil)
            }
            captureReturnOwnWindow = nil
            return
        }
        captureReturnOwnWindow = nil
        NSApp.yieldActivation(to: target)
        target.activate(options: [])
    }

    private func restart() {
        guard !isRestarting else { return }
        isRestarting = true
        model.showsPermissionHelp = false
        if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
        Task { @MainActor in
            // Let SwiftUI finish dismissing the sheet before requesting application termination.
            try? await Task.sleep(for: .milliseconds(200))
            do {
                try AppRelauncher.start(bundleURL: Bundle.main.bundleURL,
                                       parentPID: ProcessInfo.processInfo.processIdentifier)
                NSApp.terminate(nil)
            } catch {
                isRestarting = false
                model.errorMessage = "无法重启 Trove：\(error.localizedDescription)"
                showWorkspace()
            }
        }
    }
    @objc func showEditorWindow() { showEditorWindowInternal() }

    private func menuItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: L(title), action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func menuItem(_ title: String, action: Selector, key: String = "",
                          symbol: String) -> NSMenuItem {
        let item = menuItem(title, action: action, key: key)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    private func makeMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(title: "Trove", action: nil, keyEquivalent: "")
        let appMenu = NSMenu()
        appMenu.addItem(menuItem("关于 Trove", action: #selector(about)))
        let updateItem = menuItem("检查更新…", action: #selector(checkForUpdates))
        appUpdateMenuItem = updateItem
        appMenu.addItem(updateItem)
        appMenu.addItem(menuItem("偏好设置…", action: #selector(preferences), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem("退出 Trove", action: #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        let fileItem = NSMenuItem()
        let file = NSMenu(title: L("文件"))
        file.addItem(menuItem("区域截图", action: #selector(capture), key: "n"))
        file.addItem(menuItem("截图识别文字", action: #selector(ocrCapture)))
        file.addItem(menuItem("截图并翻译", action: #selector(translateCapture)))
        file.addItem(menuItem("录制 MP4 视频…", action: #selector(recordVideo)))
        file.addItem(menuItem("录制 GIF 动图…", action: #selector(recordGIF)))
        file.addItem(recordingDraftMenuItem())
        file.addItem(menuItem("自动长截图…", action: #selector(scrollAutomatic)))
        file.addItem(menuItem("手动长截图…", action: #selector(scrollManual)))
        file.addItem(menuItem("导入图片…", action: #selector(importImage), key: "o"))
        let paste = menuItem("粘贴图片", action: #selector(pasteImage), key: "v")
        paste.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(paste)
        file.addItem(menuItem("文字翻译", action: #selector(showTextTranslation), key: "t"))
        let clipboardTranslate = menuItem("翻译剪贴板", action: #selector(translateClipboard))
        clipboardTranslateMenuItem = clipboardTranslate
        file.addItem(clipboardTranslate)
        let selectionTranslate = menuItem("划词翻译", action: #selector(translateSelection))
        selectionTranslateMenuItem = selectionTranslate
        file.addItem(selectionTranslate)
        let variableName = menuItem("启动台", action: #selector(showQuickToolWindow))
        variableNameMenuItem = variableName
        file.addItem(variableName)
        file.addItem(menuItem("快捷操作", action: #selector(showQuickActionsWindow)))
        file.addItem(menuItem("工具箱", action: #selector(showToolboxWindow)))
        file.addItem(menuItem("插件中心", action: #selector(showPluginsTab)))
        let clipboardItem = menuItem("剪贴板历史", action: #selector(showClipboardWindow))
        clipboardMenuItem = clipboardItem
        file.addItem(clipboardItem)
        fileItem.submenu = file
        main.addItem(fileItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("编辑"))
        for (title, action, key) in [
            ("撤销文字编辑", Selector(("undo:")), "z"),
            ("剪切", #selector(NSText.cut(_:)), "x"),
            ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"),
            ("全选", #selector(NSText.selectAll(_:)), "a")
        ] {
            edit.addItem(NSMenuItem(title: L(title), action: action, keyEquivalent: key))
        }
        let undo = menuItem("撤销标注", action: #selector(undoMark), key: "z")
        undo.keyEquivalentModifierMask = [.command, .option]
        edit.addItem(undo)
        let redo = menuItem("重做标注", action: #selector(redoMark), key: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("窗口"))
        windowMenu.addItem(menuItem("设置", action: #selector(showWorkspace), key: "1"))
        windowMenu.addItem(menuItem("快速编辑", action: #selector(showEditorWindow)))
        windowMenu.addItem(menuItem("悬浮编辑", action: #selector(showFloatingEditor)))
        windowMenu.addItem(menuItem("快捷操作", action: #selector(showQuickActionsWindow)))
        windowMenu.addItem(menuItem("剪贴板历史", action: #selector(showClipboardWindow)))
        windowMenu.addItem(NSMenuItem(title: L("最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: L("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    @objc private func about() {
        let credits = NSMutableAttributedString(
            string: "\(L("你的 Mac 菜单栏工具箱"))\n\(L("截图、录制、翻译、剪贴板与访达工具。"))\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
        )
        if let url = URL(string: "https://github.com/youcanyoudonocannobb/Trove") {
            credits.append(NSAttributedString(
                string: "GitHub  github.com/youcanyoudonocannobb/Trove",
                attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                    .link: url
                ]
            ))
        }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Trove",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            .version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            .credits: credits
        ])
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "dev.nookbox.statusItem.main"
        statusMenu = nil
        statusItem.menu = nil
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggleStatusMenu)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        applyStatusItemPreferences()
        setupMenuBarCollapse()
        setupDockPreview()
        setupDesktopOrganizer()
        setupSystemStatus()
    }

    private func setupSystemStatus() {
        systemStatus.autoReleaseMemoryEnabled = model.autoReleaseMemoryEnabled
        systemStatus.autoReleaseMemoryThreshold = model.autoReleaseMemoryThreshold
        systemStatsCancellable = systemStatus.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatsStatusItemTitle()
            }
        statusPanelBannerObserver = systemStatus.$statusBanner
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.statusPanel?.isVisible == true else { return }
                DispatchQueue.main.async {
                    self.resizeStatusPanelKeepingTopPinned()
                }
            }
        applyStatsStatusItemPreferences()
    }

    private func applyStatsStatusItemPreferences() {
        systemStatus.autoReleaseMemoryEnabled = model.autoReleaseMemoryEnabled
        systemStatus.autoReleaseMemoryThreshold = model.autoReleaseMemoryThreshold
        systemStatus.menuBarStatsFormat = model.menuBarStatsFormat
        let shouldShow = model.showMenuBarSystemStats && model.menuBarStatsFormat != .off
        if shouldShow {
            if statsStatusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = "dev.nookbox.statusItem.stats"
                item.button?.target = self
                item.button?.action = #selector(toggleStatusPopoverFromStatsItem)
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                item.button?.toolTip = "Trove · \(L("实时系统状态"))"
                statsStatusItem = item
            }
            statsStatusItem?.isVisible = true
            systemStatus.startMonitoring(reason: "menubar")
            refreshStatsStatusItemTitle()
        } else {
            systemStatus.stopMonitoring(reason: "menubar")
            if let statsStatusItem {
                NSStatusBar.system.removeStatusItem(statsStatusItem)
                self.statsStatusItem = nil
            }
        }
    }

    private func refreshStatsStatusItemTitle() {
        guard let button = statsStatusItem?.button else { return }
        let format: MenuBarStatsFormat = model.menuBarStatsFormat == .off ? .cpuAndTemp : model.menuBarStatsFormat
        let text = systemStatus.snapshot.menuBarText(format: format)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        ]
        button.attributedTitle = NSAttributedString(string: text, attributes: attrs)
    }

    private func makeSystemStatusPopoverView() -> SystemStatusPopoverView {
        SystemStatusPopoverView(
            status: systemStatus,
            model: model,
            updater: updater,
            onOpenApp: { [weak self] in
                self?.closeStatusPanel()
                UserDefaults.standard.set(NookBoxSettingsTab.general.rawValue, forKey: "settings.selectedPage")
                self?.showWorkspace()
            },
            onOpenUpdate: { [weak self] in
                self?.closeStatusPanel()
                UserDefaults.standard.set(NookBoxSettingsTab.general.rawValue, forKey: "settings.selectedPage")
                self?.showWorkspace()
            },
            onOpenToolsMenu: { [weak self] anchor in
                guard let self else { return }
                let menu = self.ensureStatusMenu()
                self.refreshMenuBarCollapseMenuItem()
                if let panel = self.statusPanel, let contentView = panel.contentView {
                    // Drop the menu cleanly 6pt BELOW the panel's bottom edge
                    // (right-aligned to the panel) so it never covers the footer.
                    let screenBottom = panel.frame.minY - 6
                    let menuWidth = max(180, menu.size.width)
                    let targetScreenX = panel.frame.maxX - menuWidth
                    let inContent = contentView.convert(
                        panel.convertPoint(fromScreen: NSPoint(x: targetScreenX, y: screenBottom)),
                        from: nil
                    )
                    menu.popUp(positioning: nil, at: inContent, in: contentView)
                } else if let anchor, anchor.window != nil {
                    let y = anchor.isFlipped ? anchor.bounds.maxY + 6 : -6
                    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: anchor)
                } else if let button = self.statusItem?.button {
                    self.closeStatusPanel()
                    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
                }
            },
            onOpenActivityMonitor: { [weak self] in
                self?.closeStatusPanel()
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
                    ?? URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            },
            onToggleDesktopIcons: { [weak self] in
                guard let self else { return }
                self.desktopOrganizer.toggleDesktopIconsVisibility()
                self.model.desktopIconsHidden = self.desktopOrganizer.areIconsHidden
            },
            onLockScreen: { [weak self] in
                self?.closeStatusPanel()
                SystemPowerExecutor.perform(.lockScreen)
            },
            onScreenSaver: { [weak self] in
                self?.closeStatusPanel()
                SystemPowerExecutor.perform(.screenSaver)
            },
            onEmptyTrash: { [weak self] in
                self?.closeStatusPanel()
                SystemPowerExecutor.perform(.emptyTrash)
            },
            onQuit: { [weak self] in
                self?.closeStatusPanel()
                self?.quit()
            }
        )
    }

    private func ensureStatusPanel() -> NSPanel {
        if let statusPanel { return statusPanel }
        let content = makeSystemStatusPopoverView()

        let hosting = QRCodeHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let effect = RoundedVisualEffectView(cornerRadius: SystemStatusPopoverView.cornerRadius)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])

        let panel = SystemStatusFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: SystemStatusPopoverView.panelWidth, height: 480),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.appearance = model.appearanceMode.nsAppearance
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.contentView = effect

        statusPanelHosting = hosting
        statusPanel = panel
        return panel
    }

    private func toggleSystemStatusPopover(relativeTo button: NSStatusBarButton) {
        if let statusPanel, statusPanel.isVisible {
            closeStatusPanel()
            return
        }
        // Ignore the mouseUp immediately following an outside-click dismiss on the icon itself.
        if Date().timeIntervalSince(statusPanelDismissedAt) < 0.25 {
            return
        }
        if model.autoCheckForUpdates {
            updater.checkForUpdatesIfStale(maxAge: 15 * 60, silent: true)
        }
        let panel = ensureStatusPanel()
        panel.appearance = model.appearanceMode.nsAppearance
        systemStatus.startMonitoring(reason: "popover")
        statusPanelHosting?.layoutSubtreeIfNeeded()
        positionStatusPanel(panel, relativeTo: button)
        panel.invalidateShadow()
        panel.makeKeyAndOrderFront(nil)
        // Re-clamp once SwiftUI completes its first layout pass.
        DispatchQueue.main.async { [weak self] in
            self?.resizeStatusPanelKeepingTopPinned()
        }
        installStatusPanelDismissMonitors()
    }

    private func positionStatusPanel(_ panel: NSPanel, relativeTo button: NSStatusBarButton) {
        let fitting = statusPanelHosting?.fittingSize ?? NSSize(width: SystemStatusPopoverView.panelWidth, height: 480)
        let panelSize = NSSize(width: SystemStatusPopoverView.panelWidth, height: max(320, ceil(fitting.height)))

        let pointer = NSEvent.mouseLocation
        let buttonScreenRect: NSRect? = button.window.map { win in
            win.convertToScreen(button.convert(button.bounds, to: nil))
        }
        let targetScreen = NSScreen.screens.first(where: { screen in
            if let rect = buttonScreenRect, rect.width > 0, screen.frame.intersects(rect) {
                return true
            }
            return screen.frame.contains(pointer)
        }) ?? button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first

        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let screenFrame = targetScreen?.frame ?? visible
        let edgePadding: CGFloat = 8
        let topGap: CGFloat = 6

        // On macOS 27 MenuBarAgent, status item windows may report stale Y coordinates;
        // always pin the panel top just beneath the real menu bar (`visibleFrame.maxY`).
        let topY = visible.maxY - topGap
        let anchorX: CGFloat
        if let rect = buttonScreenRect, rect.width > 0, screenFrame.contains(NSPoint(x: rect.midX, y: screenFrame.midY)) {
            anchorX = rect.midX
        } else {
            anchorX = pointer.x
        }
        let minX = visible.minX + edgePadding
        let maxX = max(minX, visible.maxX - edgePadding - panelSize.width)
        let originX = min(max(anchorX - panelSize.width / 2, minX), maxX)
        let originY = max(visible.minY + edgePadding, topY - panelSize.height)

        statusPanelTopY = topY
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: panelSize), display: true)
    }

    private func resizeStatusPanelKeepingTopPinned() {
        guard let panel = statusPanel, let hosting = statusPanelHosting, panel.isVisible else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let newHeight = max(320, ceil(fitting.height))
        var frame = panel.frame
        let topY = statusPanelTopY ?? frame.maxY
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: topY)) })
            ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let clampedHeight = min(newHeight, max(320, topY - visible.minY - 8))
        guard abs(frame.height - clampedHeight) > 0.5 || abs(frame.maxY - topY) > 0.5 else { return }
        frame.size.width = SystemStatusPopoverView.panelWidth
        frame.size.height = clampedHeight
        frame.origin.y = max(visible.minY + 8, topY - clampedHeight)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func closeStatusPanel() {
        removeStatusPanelDismissMonitors()
        if let panel = statusPanel {
            if panel.isVisible {
                panel.orderOut(nil)
                statusPanelDismissedAt = Date()
            }
            panel.contentView = nil
        }
        statusPanelHosting = nil
        statusPanel = nil
        systemStatus.stopMonitoring(reason: "popover")
        scheduleMemoryTrim()
    }

    private func isStatusPanelRelatedWindow(_ window: NSWindow) -> Bool {
        if window === statusPanel
            || window === statusItem?.button?.window
            || window === statsStatusItem?.button?.window
            || window is SelectionWindow {
            return true
        }
        if window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
            || window.className.contains("Menu") {
            return true
        }
        return false
    }

    private func installStatusPanelDismissMonitors() {
        removeStatusPanelDismissMonitors()
        statusPanelGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.statusPanel, panel.isVisible else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) {
                    self.closeStatusPanel()
                }
            }
        }
        statusPanelLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.statusPanel?.isVisible == true else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.closeStatusPanel()
                    return nil
                }
                return event
            }
            if let window = event.window, !self.isStatusPanelRelatedWindow(window) {
                self.closeStatusPanel()
            }
            return event
        }
        statusPanelKeyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self, let window = notification.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                guard let self, self.statusPanel?.isVisible == true else { return }
                if !self.isStatusPanelRelatedWindow(window) {
                    self.closeStatusPanel()
                }
            }
        }
    }

    private func removeStatusPanelDismissMonitors() {
        if let monitor = statusPanelGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            statusPanelGlobalMonitor = nil
        }
        if let monitor = statusPanelLocalMonitor {
            NSEvent.removeMonitor(monitor)
            statusPanelLocalMonitor = nil
        }
        if let observer = statusPanelKeyWindowObserver {
            NotificationCenter.default.removeObserver(observer)
            statusPanelKeyWindowObserver = nil
        }
    }

    @objc private func toggleStatusPopoverFromStatsItem() {
        guard let button = statsStatusItem?.button else { return }
        if isContextMenuClick(NSApp.currentEvent) {
            let menu = ensureStatusMenu()
            closeStatusPanel()
            refreshMenuBarCollapseMenuItem()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            return
        }
        toggleSystemStatusPopover(relativeTo: button)
    }

    private func setupDesktopOrganizer() {
        desktopOrganizer.onDesktopIconsToggled = { [weak self] hidden in
            self?.model.desktopIconsHidden = hidden
        }
        desktopOrganizer.setup(
            initialState: DesktopOrganizerState(
                isEnabled: model.desktopOrganizerEnabled,
                showFloatingOrb: model.desktopOrganizerShowOrb,
                orbOpacity: model.desktopOrganizerOrbOpacity
            )
        )
        model.desktopOrganizerCanUndo = desktopOrganizer.canUndoLastOrganize
        model.desktopIconsHidden = desktopOrganizer.areIconsHidden
    }

    private func applyDesktopOrganizerPreferences() {
        desktopOrganizer.updatePreferences(
            DesktopOrganizerState(
                isEnabled: model.desktopOrganizerEnabled,
                showFloatingOrb: model.desktopOrganizerShowOrb,
                orbOpacity: model.desktopOrganizerOrbOpacity
            )
        )
        model.desktopOrganizerCanUndo = desktopOrganizer.canUndoLastOrganize
        pluginManager.syncExternalNativeState(.desktopOrganizer, enabled: model.desktopOrganizerEnabled)
    }

    private func setupDockPreview() {
        dockPreview.setup(
            initialState: DockPreviewState(
                isEnabled: model.dockPreviewEnabled,
                hoverDelay: model.dockPreviewHoverDelay,
                thumbnailSize: model.dockPreviewThumbnailSize,
                showMinimizedWindows: model.dockPreviewShowMinimized,
                showWindowControls: model.dockPreviewShowControls
            )
        )
    }

    private func applyDockPreviewPreferences() {
        dockPreview.updatePreferences(
            DockPreviewState(
                isEnabled: model.dockPreviewEnabled,
                hoverDelay: model.dockPreviewHoverDelay,
                thumbnailSize: model.dockPreviewThumbnailSize,
                showMinimizedWindows: model.dockPreviewShowMinimized,
                showWindowControls: model.dockPreviewShowControls
            )
        )
        pluginManager.syncExternalNativeState(.dockPreview, enabled: model.dockPreviewEnabled)
    }

    private func setupMenuBarCollapse() {
        menuBarCollapse.onCollapsedChanged = { [weak self] collapsed in
            guard let self else { return }
            if self.model.menuBarCollapseIsCollapsed != collapsed {
                self.model.menuBarCollapseIsCollapsed = collapsed
            }
            self.applyStatusItemPreferences()
            self.refreshMenuBarCollapseMenuItem()
        }
        menuBarCollapse.onArrangementChanged = { [weak self] arrangement in
            self?.model.menuBarCollapseNeedsRearrangement = arrangement.needsGuidance
        }
        menuBarCollapse.onIssueChanged = { [weak self] issue in
            guard let self else { return }
            self.model.menuBarCollapseIssue = issue
            self.model.menuBarCollapseNeedsRearrangement = issue.needsRearrangement
        }
        menuBarCollapse.onMainItemAppearanceChanged = { [weak self] in
            guard let self else { return }
            self.model.menuBarCollapseUsesInlineChevron = self.menuBarCollapse.usesInlineChevron
            self.applyStatusItemPreferences()
        }
        menuBarCollapse.onUnreadChanged = { [weak self] _ in
            self?.applyStatusItemPreferences()
        }
        menuBarCollapse.mainStatusItemProvider = { [weak self] in self?.statusItem }
        menuBarCollapse.onToggleAutoCollapse = { [weak self] in
            self?.model.menuBarAutoCollapse.toggle()
        }
        menuBarCollapse.onOpenSettings = { [weak self] in
            UserDefaults.standard.set(NookBoxSettingsTab.general.rawValue, forKey: "settings.selectedPage")
            self?.showWorkspace()
        }
        menuBarCollapse.setup(
            initialState: MenuBarCollapseState(
                isEnabled: model.menuBarCollapseEnabled,
                isCollapsed: model.menuBarCollapseIsCollapsed,
                autoCollapseEnabled: model.menuBarAutoCollapse,
                autoCollapseSeconds: model.menuBarAutoCollapseSeconds
            )
        )
        model.menuBarCollapseUsesInlineChevron = menuBarCollapse.usesInlineChevron
        applyStatusItemPreferences()
        refreshMenuBarCollapseMenuItem()
    }

    private func applyMenuBarCollapsePreferences() {
        menuBarCollapse.updatePreferences(
            enabled: model.menuBarCollapseEnabled,
            autoCollapseEnabled: model.menuBarAutoCollapse,
            autoCollapseSeconds: model.menuBarAutoCollapseSeconds
        )
        pluginManager.syncExternalNativeState(.menuBarCollapse, enabled: model.menuBarCollapseEnabled)
        invalidateStatusMenu()
        refreshMenuBarCollapseMenuItem()
    }

    private func invalidateStatusMenu() {
        statusMenu = nil
        statusUpdateMenuItem = nil
        menuBarCollapseMenuItem = nil
    }

    private func ensureStatusMenu() -> NSMenu {
        if let existing = statusMenu { return existing }
        let menu = makeStatusMenu()
        statusMenu = menu
        return menu
    }

    private func refreshMenuBarCollapseMenuItem() {
        guard let item = menuBarCollapseMenuItem else { return }
        let collapsed = menuBarCollapse.state.isCollapsed
        let titleKey = collapsed ? "展开菜单栏图标" : "收起菜单栏图标"
        let symbol = collapsed ? "chevron.left" : "chevron.right"
        item.title = L(titleKey)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    @objc private func toggleMenuBarCollapse() {
        menuBarCollapse.toggle()
    }

    /// Shows a global hotkey as the item's native, right-aligned key
    /// equivalent. The registered hotkey still handles the key press.
    private func applyHotkey(_ hotkey: HotkeySettings, to item: NSMenuItem?) {
        guard let item else { return }
        let key = hotkey.carbonModifiers == 0 ? "" : hotkey.menuKeyEquivalent
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = key.isEmpty ? [] : hotkey.cocoaModifiers
    }

    private func hotkeyMenuItem(_ title: String, action: Selector, symbol: String,
                                hotkey: HotkeySettings?) -> NSMenuItem {
        let item = menuItem(title, action: action, symbol: symbol)
        if let hotkey { applyHotkey(hotkey, to: item) }
        return item
    }

    private func submenuItem(_ title: String, symbol: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: L(title), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let submenu = NSMenu(title: L(title))
        for child in items { submenu.addItem(child) }
        item.submenu = submenu
        return item
    }

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let captureItems: [NSMenuItem] = [
            hotkeyMenuItem("区域截图", action: #selector(capture), symbol: "viewfinder",
                           hotkey: model.captureHotkey),
            hotkeyMenuItem("截图识别文字", action: #selector(ocrCapture), symbol: "text.viewfinder",
                           hotkey: model.ocrCaptureHotkey),
            hotkeyMenuItem("截图并翻译", action: #selector(translateCapture), symbol: "character.bubble",
                           hotkey: model.translateHotkey),
            .separator(),
            hotkeyMenuItem("自动长截图…", action: #selector(scrollAutomatic), symbol: "rectangle.expand.vertical",
                           hotkey: model.customHotkeys[.scrollAutomatic]),
            hotkeyMenuItem("手动长截图…", action: #selector(scrollManual), symbol: "hand.point.up",
                           hotkey: model.customHotkeys[.scrollManual]),
            .separator(),
            hotkeyMenuItem("录制 MP4 视频…", action: #selector(recordVideo), symbol: "record.circle",
                           hotkey: model.customHotkeys[.recordVideo]),
            hotkeyMenuItem("录制 GIF 动图…", action: #selector(recordGIF), symbol: "photo.on.rectangle.angled",
                           hotkey: model.customHotkeys[.recordGIF]),
            .separator(),
            hotkeyMenuItem("导入图片…", action: #selector(importImage), symbol: "photo.badge.plus",
                           hotkey: model.customHotkeys[.importImage]),
            hotkeyMenuItem("粘贴图片", action: #selector(pasteImage), symbol: "doc.on.clipboard.fill",
                           hotkey: model.customHotkeys[.pasteImage])
        ]
        menu.addItem(submenuItem("截图与录屏", symbol: "viewfinder", items: captureItems))

        let translationItems: [NSMenuItem] = [
            hotkeyMenuItem("文字翻译", action: #selector(newText), symbol: "text.bubble",
                           hotkey: model.customHotkeys[.textTranslation]),
            hotkeyMenuItem("翻译剪贴板", action: #selector(translateClipboard), symbol: "character.book.closed",
                           hotkey: model.clipboardTranslateHotkey),
            hotkeyMenuItem("划词翻译", action: #selector(translateSelection), symbol: "text.cursor",
                           hotkey: model.selectionTranslateHotkey)
        ]
        menu.addItem(submenuItem("翻译", symbol: "globe", items: translationItems))

        let toolItems: [NSMenuItem] = [
            hotkeyMenuItem("剪贴板历史", action: #selector(showClipboardWindow), symbol: "doc.on.clipboard",
                           hotkey: model.clipboardHotkey),
            hotkeyMenuItem("启动台", action: #selector(showQuickToolWindow), symbol: "magnifyingglass",
                           hotkey: model.variableNamingHotkey),
            hotkeyMenuItem("快捷操作", action: #selector(showQuickActionsWindow), symbol: "bolt",
                           hotkey: model.customHotkeys[.quickActions]),
            hotkeyMenuItem("工具箱", action: #selector(showToolboxWindow), symbol: "wrench.and.screwdriver",
                           hotkey: model.customHotkeys[.toolbox]),
            menuItem("插件中心", action: #selector(showPluginsTab), symbol: "puzzlepiece.extension")
        ]
        menu.addItem(submenuItem("效率工具", symbol: "square.grid.2x2", items: toolItems))

        menu.addItem(.separator())
        if model.menuBarCollapseEnabled {
            let collapsed = menuBarCollapse.state.isCollapsed
            let collapseItem = menuItem(
                collapsed ? "展开菜单栏图标" : "收起菜单栏图标",
                action: #selector(toggleMenuBarCollapse),
                symbol: collapsed ? "chevron.left" : "chevron.right"
            )
            menuBarCollapseMenuItem = collapseItem
            menu.addItem(collapseItem)
        } else {
            menuBarCollapseMenuItem = nil
        }
        menu.addItem(hotkeyMenuItem("偏好设置…", action: #selector(preferences), symbol: "gearshape",
                                    hotkey: model.customHotkeys[.preferences]))
        let updateItem = hotkeyMenuItem("检查更新…", action: #selector(checkForUpdates),
                                        symbol: "arrow.triangle.2.circlepath",
                                        hotkey: model.customHotkeys[.checkForUpdates])
        statusUpdateMenuItem = updateItem
        menu.addItem(updateItem)
        refreshUpdateMenuItems()
        menu.addItem(.separator())
        menu.addItem(menuItem("退出 Trove", action: #selector(quit), symbol: "power"))
        return menu
    }

    @objc private func checkForUpdates() {
        UserDefaults.standard.set(NookBoxSettingsTab.general.rawValue, forKey: "settings.selectedPage")
        showWorkspace()
        if !updater.isBusy {
            updater.checkForUpdates(silent: false)
        }
    }

    private func refreshUpdateMenuItems() {
        let title: String
        let hasUpdate = updater.availableRelease != nil
        if let release = updater.availableRelease {
            title = "\(L("更新到")) v\(release.version)…"
        } else {
            title = L("检查更新…")
        }
        appUpdateMenuItem?.title = title
        statusUpdateMenuItem?.title = title
        if hasUpdate {
            let config = NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed])
            let icon = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            icon?.isTemplate = false
            statusUpdateMenuItem?.image = icon
        } else {
            statusUpdateMenuItem?.image = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: nil
            )
        }
        refreshStatusUpdateBadge()
    }

    /// Red dot on the top-right corner of the menu bar icon while a newer release is waiting.
    private func refreshStatusUpdateBadge() {
        guard let button = statusItem?.button else { return }
        let release = updater.availableRelease
        if release != nil {
            button.wantsLayer = true
            if statusUpdateBadge == nil || statusUpdateBadge?.superview !== button {
                statusUpdateBadge?.removeFromSuperview()
                let badge = StatusUpdateBadgeView()
                badge.translatesAutoresizingMaskIntoConstraints = false
                badge.layer?.zPosition = 10
                button.addSubview(badge)
                let centerX = badge.centerXAnchor.constraint(
                    equalTo: button.centerXAnchor,
                    constant: StatusUpdateBadgeView.offsetX
                )
                statusUpdateBadgeCenterX = centerX
                NSLayoutConstraint.activate([
                    badge.widthAnchor.constraint(equalToConstant: StatusUpdateBadgeView.side),
                    badge.heightAnchor.constraint(equalToConstant: StatusUpdateBadgeView.side),
                    centerX,
                    badge.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: StatusUpdateBadgeView.offsetY)
                ])
                statusUpdateBadge = badge
            }
        }
        let paired = menuBarCollapse.usesInlineChevron
        let inlineShift: CGFloat = paired ? MenuBarCollapseState.mainBadgeShiftXWhenPaired : 0
        statusUpdateBadgeCenterX?.constant = StatusUpdateBadgeView.offsetX + inlineShift
        // Render the update red dot directly inside the status bar NSImage in BOTH
        // paired and unpaired modes so macOS 27 MenuBarAgent never drops subviews.
        statusUpdateBadge?.isHidden = true
        statusUpdateBadge?.needsDisplay = true

        let showUnreadBadge = paired
            && menuBarCollapse.state.isCollapsed
            && !menuBarCollapse.unreadItems.isEmpty
        collapseUnreadBadge?.isHidden = true
        collapseUnreadBadge?.needsDisplay = true
        button.needsDisplay = true
        if showUnreadBadge {
            let summary = MenuBarCollapseState.unreadSummaryText(menuBarCollapse.unreadItems)
            button.toolTip = "\(L("有新消息"))：\(summary) · \(L("点击左侧箭头展开"))"
            button.setAccessibilityLabel("Trove \(L("菜单")) · \(L("有新消息"))")
        } else if let release {
            button.toolTip = "Trove · \(L("发现新版本")) v\(release.version)"
            button.setAccessibilityLabel("Trove \(L("菜单")) · \(L("发现新版本")) v\(release.version)")
        } else if paired {
            let toggleHint = menuBarCollapse.state.isCollapsed
                ? L("点击左侧箭头展开已收起的图标")
                : L("点击左侧箭头收起左侧图标")
            button.toolTip = "Trove · \(toggleHint)"
            button.setAccessibilityLabel("Trove \(L("菜单"))")
        } else {
            button.toolTip = "Trove · \(L("菜单栏工具箱"))"
            button.setAccessibilityLabel("Trove \(L("菜单"))")
        }
    }

    private func clickHitsCollapseArrow(_ button: NSStatusBarButton, event: NSEvent?) -> Bool {
        guard menuBarCollapse.usesInlineChevron,
              let window = button.window,
              let imageWidth = button.image?.size.width else {
            return false
        }
        // On macOS 27, MenuBarAgent forwards status item clicks with
        // `event.locationInWindow` pinned to the button center `(midX, midY)`
        // even when `event.window === button.window`. Prefer the real screen
        // cursor (`NSEvent.mouseLocation`) whenever it sits inside the item window.
        let pointer = NSEvent.mouseLocation
        let inWindow: NSPoint
        if window.frame.insetBy(dx: -2, dy: -2).contains(pointer) {
            inWindow = window.convertPoint(fromScreen: pointer)
        } else if let event, event.window === window {
            inWindow = event.locationInWindow
        } else {
            return false
        }
        let local = button.convert(inWindow, from: nil)
        let threshold = button.bounds.midX - imageWidth / 2
            + MenuBarCollapseState.arrowSlotWidth
            + MenuBarCollapseState.slotDividerWidth / 2
        return local.x < threshold
    }

    private func isContextMenuClick(_ event: NSEvent?) -> Bool {
        if let event {
            switch event.type {
            case .rightMouseDown, .rightMouseUp:
                return true
            case .leftMouseDown, .leftMouseUp:
                return event.modifierFlags.contains(.control)
            default:
                break
            }
        }
        return NSEvent.pressedMouseButtons != 0 && NSEvent.modifierFlags.contains(.control)
    }

    @objc private func toggleStatusMenu() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if menuBarCollapse.usesInlineChevron, clickHitsCollapseArrow(button, event: event) {
            if isContextMenuClick(event) {
                menuBarCollapse.showContextMenu(from: button)
            } else {
                menuBarCollapse.toggle()
            }
            return
        }
        if isContextMenuClick(event) {
            let menu = ensureStatusMenu()
            closeStatusPanel()
            refreshMenuBarCollapseMenuItem()
            if model.autoCheckForUpdates {
                updater.checkForUpdatesIfStale(maxAge: 15 * 60, silent: true)
            }
            let point = NSPoint(x: 0, y: button.bounds.height + 4)
            button.highlight(true)
            menu.popUp(positioning: nil, at: point, in: button)
            button.highlight(false)
            return
        }
        toggleSystemStatusPopover(relativeTo: button)
    }

    private func applyStatusItemPreferences() {
        guard let statusItem else { return }
        statusItem.isVisible = model.showsMenuBarIcon
        applyStatsStatusItemPreferences()
        let baseImage = BrandArtwork.menuBarImage(
            tintHex: model.menuBarIconStyle.colorHex,
            customImageData: model.menuBarIconStyle == .custom ? model.customMenuBarIconData : nil
        )
        let hasUpdate = updater.availableRelease != nil
        let appearance = statusItem.button?.effectiveAppearance ?? NSApp.effectiveAppearance
        let match = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
        let isDark = match == .darkAqua || match == .vibrantDark
        let fg: NSColor = isDark ? .white : .black
        if menuBarCollapse.usesInlineChevron {
            statusItem.length = NSStatusItem.variableLength
            let hasUnread = menuBarCollapse.state.isCollapsed && !menuBarCollapse.unreadItems.isEmpty
            statusItem.button?.image = MenuBarCollapseState.compositeStatusImage(
                baseImage: baseImage,
                isCollapsed: menuBarCollapse.state.isCollapsed,
                hasUnreadBadge: hasUnread,
                hasUpdateBadge: hasUpdate,
                foregroundColor: fg
            )
        } else {
            statusItem.length = NSStatusItem.squareLength
            statusItem.button?.image = hasUpdate
                ? MenuBarCollapseState.badgedStatusImage(baseImage: baseImage, foregroundColor: fg)
                : baseImage
        }
        refreshStatusUpdateBadge()
    }

    private func refreshLocalization() {
        AppLocalization.invalidateCache()
        finderActions.publishSettings()
        makeMenu()
        if statusItem != nil {
            invalidateStatusMenu()
            applyStatusItemPreferences()
        }
        closeStatusPanel()
        statusPanelHosting = nil
        statusPanel = nil
        menuBarCollapse.refreshLocalization()
        refreshMenuBarCollapseMenuItem()
        refreshUpdateMenuItems()
        window?.title = L("偏好设置")
        dismissManagedWindow(toolboxWindow)
        toolboxWindow = nil
        quickToolWindow?.orderOut(nil)
        quickToolWindow?.contentView = nil
        quickToolWindow = nil
        dismissManagedWindow(quickActionsWindow)
        quickActionsWindow = nil
        dismissManagedWindow(clipboardWindow)
        clipboardWindow = nil
        if let editor = editorWindow {
            if editor.isVisible {
                editor.contentView = NSHostingView(
                    rootView: CaptureEditorView(model: model)
                        .environment(\.locale, model.appLanguage.locale)
                )
            } else {
                dismissManagedWindow(editor)
                editorWindow = nil
            }
        }
        for (pluginID, win) in pluginWindows {
            if let plugin = pluginManager.installedPlugin(id: pluginID) {
                win.title = "Trove · \(plugin.manifest.localizedName)"
            } else if let nativeID = NativePluginID(rawValue: pluginID),
                      let desc = pluginManager.nativeDescriptor(for: nativeID) {
                win.title = "Trove · \(desc.manifest.localizedName)"
                if !win.isVisible {
                    closePluginWindow(id: pluginID)
                }
            }
        }
    }

    @objc private func showPluginsTab() {
        UserDefaults.standard.set(NookBoxSettingsTab.plugins.rawValue, forKey: "settings.selectedPage")
        showWorkspace()
    }

    private func syncNativePluginStatesOnLaunch() {
        pluginManager.syncExternalNativeState(.dockPreview, enabled: model.dockPreviewEnabled)
        pluginManager.syncExternalNativeState(.menuBarCollapse, enabled: model.menuBarCollapseEnabled)
        pluginManager.syncExternalNativeState(.desktopOrganizer, enabled: model.desktopOrganizerEnabled)
        pluginManager.syncExternalNativeState(.clipboard, enabled: clipboard.monitorsSystem)
        if !pluginManager.isNativeEnabled(.systemMonitor), model.menuBarStatsFormat != .off {
            model.menuBarStatsFormat = .off
        }
    }

    private func handleNativePluginToggled(_ id: NativePluginID, enabled: Bool) {
        switch id {
        case .json, .markdown, .encoding, .qrcode, .pdf, .watermark, .codeConvert, .identityGenerator:
            if !enabled {
                closePluginWindow(id: id.rawValue)
            }
        case .systemMonitor:
            if !enabled {
                closePluginWindow(id: id.rawValue)
                closeStatusPanel()
                if model.menuBarStatsFormat != .off {
                    model.menuBarStatsFormat = .off
                }
            }
        case .clipboard:
            if clipboard.monitorsSystem != enabled {
                clipboard.monitorsSystem = enabled
            }
            if enabled {
                clipboard.start()
            } else {
                clipboard.stop()
                dismissManagedWindow(clipboardWindow)
            }
        case .quickActions:
            if !enabled {
                dismissManagedWindow(quickActionsWindow)
            }
        case .textTranslation:
            if !enabled, model.isTextWorkspace {
                hideEditorWindow(releaseContent: true)
            }
        case .colorPicker:
            break
        case .dockPreview:
            if model.dockPreviewEnabled != enabled {
                model.dockPreviewEnabled = enabled
            }
        case .menuBarCollapse:
            if model.menuBarCollapseEnabled != enabled {
                model.menuBarCollapseEnabled = enabled
            }
        case .desktopOrganizer:
            if model.desktopOrganizerEnabled != enabled {
                model.desktopOrganizerEnabled = enabled
            }
        }
    }

    private func openNativePluginSettings(_ id: NativePluginID) {
        let targetPage: String
        switch id {
        case .clipboard:
            targetPage = "clipboard"
        case .textTranslation:
            targetPage = "translation"
        case .systemMonitor:
            targetPage = pluginManager.isNativeEnabled(.systemMonitor)
                ? NookBoxSettingsTab.system.rawValue
                : NookBoxSettingsTab.plugins.rawValue
        case .dockPreview, .menuBarCollapse, .desktopOrganizer:
            targetPage = NookBoxSettingsTab.general.rawValue
        default:
            targetPage = NookBoxSettingsTab.plugins.rawValue
        }
        UserDefaults.standard.set(targetPage, forKey: "settings.selectedPage")
        showWorkspace()
    }

    /// Opens a built-in native plugin in its own dedicated independent window
    /// (or triggers its associated macOS tool/panel).
    private func openNativePluginWindow(_ id: NativePluginID) {
        if !pluginManager.isNativeEnabled(id) {
            pluginManager.setNativeEnabled(id, enabled: true)
        }
        switch id {
        case .json, .markdown, .encoding, .qrcode, .pdf, .watermark, .codeConvert:
            guard let tabRaw = id.toolboxTabRawValue,
                  let tab = ToolboxView.Tab(rawValue: tabRaw),
                  let descriptor = pluginManager.nativeDescriptor(for: id) else { return }
            openStandaloneToolboxPluginWindow(id: id, tab: tab, descriptor: descriptor)
        case .systemMonitor:
            guard let descriptor = pluginManager.nativeDescriptor(for: id) else { return }
            openStandaloneSystemMonitorWindow(descriptor: descriptor)
        case .identityGenerator:
            guard let descriptor = pluginManager.nativeDescriptor(for: id) else { return }
            openStandaloneIdentityStudioWindow(descriptor: descriptor)
        case .clipboard:
            showClipboardWindow()
        case .quickActions:
            showQuickActionsWindow()
        case .textTranslation:
            showTextTranslation()
        case .colorPicker:
            startScreenColorPicker()
        case .desktopOrganizer:
            desktopOrganizer.toggleBoard()
        case .menuBarCollapse:
            menuBarCollapse.toggle()
        case .dockPreview:
            openNativePluginSettings(.dockPreview)
        }
    }

    private func openStandaloneToolboxPluginWindow(
        id: NativePluginID,
        tab: ToolboxView.Tab,
        descriptor: NativePluginDescriptor
    ) {
        dismissActiveCaptureForPanel()
        closeStatusPanel()
        if let existing = pluginWindows[id.rawValue] {
            existing.title = "Trove · \(descriptor.manifest.localizedName)"
            let pinned = pluginSessions[id.rawValue]?.isPinned ?? false
            presentManagedWindow(existing, pinned: pinned)
            return
        }

        let size = descriptor.manifest.preferredWindowSize
        let created = ToolboxPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "Trove · \(descriptor.manifest.localizedName)"
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.titlebarSeparatorStyle = .none
        created.isReleasedWhenClosed = false
        created.isMovableByWindowBackground = true
        created.delegate = self
        created.appearance = model.appearanceMode.nsAppearance
        created.backgroundColor = Palette.nsWindowBackground
        created.minSize = descriptor.manifest.minimumWindowSize

        let session = PluginRuntimeSession()
        pluginSessions[id.rawValue] = session
        created.contentView = NSHostingView(
            rootView: ToolboxView(
                model: model,
                pluginManager: pluginManager,
                onCopySuccess: { [weak created] in
                    created?.close()
                },
                lockedTab: tab,
                nativeDescriptor: descriptor,
                session: session,
                onTogglePin: { [weak self, weak created] pinned in
                    guard let self, let created else { return }
                    self.applyWindowPinState(created, pinned: pinned)
                }
            )
            .environment(\.locale, model.appLanguage.locale)
        )
        created.center()
        cascadePluginWindow(created)
        pluginWindows[id.rawValue] = created
        presentManagedWindow(created, pinned: false)
    }

    private func openStandaloneSystemMonitorWindow(descriptor: NativePluginDescriptor) {
        dismissActiveCaptureForPanel()
        closeStatusPanel()
        let key = descriptor.id
        if let existing = pluginWindows[key] {
            existing.title = "Trove · \(descriptor.manifest.localizedName)"
            let pinned = pluginSessions[key]?.isPinned ?? false
            presentManagedWindow(existing, pinned: pinned)
            return
        }

        let size = descriptor.manifest.preferredWindowSize
        let created = PluginWindow(
            pluginID: key,
            contentRect: NSRect(origin: .zero, size: size)
        )
        created.title = "Trove · \(descriptor.manifest.localizedName)"
        created.delegate = self
        created.appearance = model.appearanceMode.nsAppearance
        created.backgroundColor = Palette.nsWindowBackground
        created.minSize = descriptor.manifest.minimumWindowSize

        let session = PluginRuntimeSession()
        pluginSessions[key] = session
        created.contentView = NSHostingView(
            rootView: StandaloneSystemMonitorPluginView(
                descriptor: descriptor,
                status: systemStatus,
                model: model,
                session: session,
                onTogglePin: { [weak self, weak created] pinned in
                    guard let self, let created else { return }
                    self.applyWindowPinState(created, pinned: pinned)
                },
                onToggleDesktopIcons: { [weak self] in
                    guard let self else { return }
                    self.desktopOrganizer.toggleDesktopIconsVisibility()
                    self.model.desktopIconsHidden = self.desktopOrganizer.areIconsHidden
                }
            )
            .environment(\.locale, model.appLanguage.locale)
        )
        created.center()
        cascadePluginWindow(created)
        pluginWindows[key] = created
        presentManagedWindow(created, pinned: false)
    }

    private func openStandaloneIdentityStudioWindow(descriptor: NativePluginDescriptor) {
        dismissActiveCaptureForPanel()
        closeStatusPanel()
        let key = descriptor.id
        if let existing = pluginWindows[key] {
            existing.title = "Trove · \(descriptor.manifest.localizedName)"
            let pinned = pluginSessions[key]?.isPinned ?? false
            presentManagedWindow(existing, pinned: pinned)
            return
        }

        let size = descriptor.manifest.preferredWindowSize
        let created = PluginWindow(
            pluginID: key,
            contentRect: NSRect(origin: .zero, size: size)
        )
        created.title = "Trove · \(descriptor.manifest.localizedName)"
        created.delegate = self
        created.appearance = model.appearanceMode.nsAppearance
        created.backgroundColor = Palette.nsWindowBackground
        created.minSize = descriptor.manifest.minimumWindowSize

        let session = PluginRuntimeSession()
        pluginSessions[key] = session
        created.contentView = NSHostingView(
            rootView: StandaloneIdentityStudioPluginView(
                descriptor: descriptor,
                model: model,
                session: session,
                onTogglePin: { [weak self, weak created] pinned in
                    guard let self, let created else { return }
                    self.applyWindowPinState(created, pinned: pinned)
                }
            )
            .environment(\.locale, model.appLanguage.locale)
        )
        created.center()
        cascadePluginWindow(created)
        pluginWindows[key] = created
        presentManagedWindow(created, pinned: false)
    }

    private func cascadePluginWindow(_ window: NSWindow) {
        let cascadeOffset = CGFloat((pluginWindows.count % 6) * 26)
        guard cascadeOffset > 0 else { return }
        var origin = window.frame.origin
        origin.x += cascadeOffset
        origin.y -= cascadeOffset
        window.setFrameOrigin(origin)
    }

    private func openPluginWindow(id: String) {
        if let nativeID = NativePluginID(rawValue: id) {
            openNativePluginWindow(nativeID)
            return
        }
        guard let plugin = pluginManager.installedPlugin(id: id) else { return }
        openPluginWindow(plugin)
    }

    /// Opens each plugin in its own independent `NSWindow` so multiple plugins
    /// can run side by side without interfering with one another.
    private func openPluginWindow(_ plugin: InstalledPlugin) {
        dismissActiveCaptureForPanel()
        closeStatusPanel()
        if let existing = pluginWindows[plugin.id] {
            existing.title = "Trove · \(plugin.manifest.localizedName)"
            let pinned = pluginSessions[plugin.id]?.isPinned ?? false
            presentManagedWindow(existing, pinned: pinned)
            return
        }

        let size = plugin.manifest.preferredWindowSize
        let created = PluginWindow(
            pluginID: plugin.id,
            contentRect: NSRect(origin: .zero, size: size)
        )
        created.title = "Trove · \(plugin.manifest.localizedName)"
        created.delegate = self
        created.appearance = model.appearanceMode.nsAppearance
        created.backgroundColor = Palette.nsWindowBackground
        created.minSize = plugin.manifest.minimumWindowSize

        let session = PluginRuntimeSession()
        pluginSessions[plugin.id] = session
        created.contentView = NSHostingView(
            rootView: PluginRuntimeView(
                plugin: plugin,
                model: model,
                manager: pluginManager,
                session: session,
                onCopyText: { [weak self] text in
                    self?.copyGeneratedText(text)
                },
                onTogglePin: { [weak self, weak created] pinned in
                    guard let self, let created else { return }
                    self.applyWindowPinState(created, pinned: pinned)
                },
                onRevealInFinder: {
                    NSWorkspace.shared.activateFileViewerSelecting([plugin.directoryURL])
                }
            )
            .environment(\.locale, model.appLanguage.locale)
        )
        created.center()
        let cascadeOffset = CGFloat((pluginWindows.count % 6) * 26)
        if cascadeOffset > 0 {
            var origin = created.frame.origin
            origin.x += cascadeOffset
            origin.y -= cascadeOffset
            created.setFrameOrigin(origin)
        }
        pluginWindows[plugin.id] = created
        presentManagedWindow(created, pinned: false)
    }

    private func closePluginWindow(id: String) {
        if let win = pluginWindows.removeValue(forKey: id) {
            pluginSessions.removeValue(forKey: id)
            win.contentView = nil
            dismissManagedWindow(win)
        }
    }

    private func setupHotkeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard result == noErr else { return result }
            guard identifier.signature == AppDelegate.hotkeySignature else {
                return OSStatus(eventNotHandledErr)
            }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            let id = identifier.id
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    delegate.dispatchHotkey(id: id)
                }
            } else {
                Task { @MainActor in
                    delegate.dispatchHotkey(id: id)
                }
            }
            return noErr
        }, 1, &eventType, pointer, &eventHandler)
        guard status == noErr else {
            Self.hotkeyLogger.error("InstallEventHandler failed with OSStatus \(status, privacy: .public)")
            model.hotkeyAvailable = false
            return
        }
        lastKeyboardLayoutID = Self.currentKeyboardLayoutID()
        installHotkeyRecoveryObservers()
        registerHotkeys()
        if !failedHotkeyIDs.isEmpty {
            scheduleHotkeyRecovery(initialDelay: .milliseconds(1500), rebindAll: false)
        }
    }

    private func installHotkeyRecoveryObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        hotkeyObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hotkeyRecoveryTask?.cancel()
                self.hotkeyRecoveryTask = nil
                self.unregisterAllHotkeys()
            }
        })
        hotkeyObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleHotkeyRecovery(initialDelay: .milliseconds(500), rebindAll: true)
            }
        })
        hotkeyObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleHotkeyRecovery(initialDelay: .milliseconds(300), rebindAll: true)
            }
        })
        distributedHotkeyObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Only re-register when the physical keyboard layout changes,
                // so routine Chinese/English IME toggling does not churn hotkeys.
                let layout = Self.currentKeyboardLayoutID()
                guard layout != self.lastKeyboardLayoutID else { return }
                self.lastKeyboardLayoutID = layout
                self.scheduleHotkeyRecovery(initialDelay: .milliseconds(250), rebindAll: true)
            }
        })
    }

    private static func currentKeyboardLayoutID() -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private func scheduleHotkeyRecovery(initialDelay: Duration, rebindAll: Bool) {
        hotkeyRecoveryTask?.cancel()
        hotkeyRecoveryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: initialDelay) } catch { return }
            guard let self, !self.hotkeyCaptureState.isCapturing else { return }
            if rebindAll || self.registeredHotkeys.isEmpty {
                self.registerHotkeys()
            } else {
                self.retryFailedHotkeys()
            }
            if !self.failedHotkeyIDs.isEmpty {
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                guard !self.hotkeyCaptureState.isCapturing else { return }
                self.retryFailedHotkeys()
            }
            self.hotkeyRecoveryTask = nil
        }
    }

    private func dispatchHotkey(id: UInt32) {
        let now = ContinuousClock().now
        if let last = lastHotkeyDispatch, last.id == id, last.at.duration(to: now) < .milliseconds(80) {
            return
        }
        lastHotkeyDispatch = (id, now)
        if id == 3 || id == 4 {
            if clipboardWindow?.isVisible == true { closeClipboardWindow() }
            else if id == 3 { scrollCapture?.cancel() }
            else if recordingAnnotationState?.isDrawingEnabled == true {
                recordingAnnotationState?.exitDrawingMode()
            } else { cancelRecording() }
        }
        else if id == 5 { showClipboardWindow() }
        else if id == 6 { translateClipboard() }
        else if id == 7 {
            if screenColorPicker.isActive {
                screenColorPicker.cancel(notify: true)
            } else {
                captureController?.cancelByUser()
            }
        }
        else if id == 8 { translateSelection() }
        else if id == 9 { showQuickToolWindow() }
        else if id == 10 { model.captureForOCR(copyToClipboardOnly: true) }
        else if let custom = CustomHotkeyAction.allCases.first(where: { $0.hotkeyID == id }) {
            performCustomHotkey(custom)
        }
        else { model.capture(translate: id == 2) }
    }

    private func registeredHotkeyEntries() -> [(UInt32, HotkeySettings)] {
        var entries: [(UInt32, HotkeySettings)] = [
            (UInt32(1), model.captureHotkey),
            (UInt32(2), model.translateHotkey),
            (UInt32(5), model.clipboardHotkey),
            (UInt32(6), model.clipboardTranslateHotkey),
            (UInt32(8), model.selectionTranslateHotkey),
            (UInt32(9), model.variableNamingHotkey),
            (UInt32(10), model.ocrCaptureHotkey)
        ]
        for action in CustomHotkeyAction.allCases {
            if let settings = model.customHotkeys[action] {
                entries.append((action.hotkeyID, settings))
            }
        }
        return entries
    }

    /// Fallback when a registered shortcut reaches NookBox's own keyDown loop
    /// (e.g. while a floating panel text field is focused) so Option/Shift combos
    /// trigger their NookBox action instead of typing stray characters like "Í".
    private func matchingRegisteredHotkeyID(for event: NSEvent) -> UInt32? {
        guard !hotkeyCaptureState.isCapturing else { return nil }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.isEmpty else { return nil }
        let keyCode = UInt32(event.keyCode)
        let hasMarkedText = (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true
        for (id, settings) in registeredHotkeyEntries() {
            guard settings.carbonModifiers != 0,
                  settings.keyCode == keyCode,
                  settings.cocoaModifiers == flags else { continue }
            if hasMarkedText && flags == .shift { continue }
            return id
        }
        return nil
    }

    private func recordingDraftMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("复制之前的录制"), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: L("复制之前的录制"))
        menu.delegate = self
        item.submenu = menu
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == L("复制之前的录制") else { return }
        menu.removeAllItems()
        if pendingRecordings.isEmpty {
            let empty = NSMenuItem(title: L("没有待保存的录制"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for draft in pendingRecordings {
            let item = menuItem("\(draft.format.title) · \(draft.createdAt.formatted(.dateTime.month().day().hour().minute().second()))",
                                action: #selector(saveRecordingItem(_:)))
            item.representedObject = draft.url
            menu.addItem(item)
        }
    }

    @objc private func saveRecordingItem(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL,
              let draft = pendingRecordings.first(where: { $0.url == url }) else { return }
        copyRecordingToClipboard(draft)
    }

    private func performCustomHotkey(_ action: CustomHotkeyAction) {
        switch action {
        case .scrollAutomatic: scrollAutomatic()
        case .scrollManual: scrollManual()
        case .recordVideo: recordVideo()
        case .recordGIF: recordGIF()
        case .importImage: importImage()
        case .pasteImage: pasteImage()
        case .textTranslation: newText()
        case .quickActions: showQuickActionsWindow()
        case .toolbox: showToolboxWindow()
        case .screenColorPicker: model.pickScreenColor?()
        case .pdfTools:
            openNativePluginWindow(.pdf)
        case .qrGenerator:
            openNativePluginWindow(.qrcode)
        case .imageWatermark:
            openNativePluginWindow(.watermark)
        case .codeConverter:
            openNativePluginWindow(.codeConvert)
        case .toggleMenuBarCollapse:
            if model.menuBarCollapseEnabled {
                menuBarCollapse.toggle()
            } else {
                model.menuBarCollapseEnabled = true
            }
        case .toggleDockPreview:
            model.dockPreviewEnabled.toggle()
        case .toggleDesktopOrganizer:
            if !model.desktopOrganizerEnabled {
                model.desktopOrganizerEnabled = true
            }
            desktopOrganizer.toggleBoard()
        case .organizeDesktopNow:
            desktopOrganizer.organizeDesktopNow()
            model.desktopOrganizerCanUndo = desktopOrganizer.canUndoLastOrganize
        case .toggleDesktopIcons:
            desktopOrganizer.toggleDesktopIconsVisibility()
            model.desktopIconsHidden = desktopOrganizer.areIconsHidden
        case .preferences: preferences()
        case .checkForUpdates: checkForUpdates()
        }
    }

    private func unregisterAllHotkeys() {
        for ref in registeredHotkeys.values {
            UnregisterEventHotKey(ref)
        }
        registeredHotkeys.removeAll()
    }

    private func registerHotkeys() {
        unregisterAllHotkeys()
        failedHotkeyIDs.removeAll()
        for (id, settings) in registeredHotkeyEntries() {
            registerSingleHotkey(id: id, settings: settings)
        }
        model.hotkeyAvailable = failedHotkeyIDs.isEmpty
        updateStatusMenuHotkeys()
    }

    private func retryFailedHotkeys() {
        guard !failedHotkeyIDs.isEmpty else { return }
        var recovered = false
        let entries = registeredHotkeyEntries()
        for (id, settings) in entries where failedHotkeyIDs.contains(id) && registeredHotkeys[id] == nil {
            if registerSingleHotkey(id: id, settings: settings) {
                recovered = true
            }
        }
        model.hotkeyAvailable = failedHotkeyIDs.isEmpty
        if recovered { updateStatusMenuHotkeys() }
    }

    @discardableResult
    private func registerSingleHotkey(id: UInt32, settings: HotkeySettings) -> Bool {
        guard settings.carbonModifiers != 0 else {
            failedHotkeyIDs.insert(id)
            Self.hotkeyLogger.error("Hotkey \(id, privacy: .public) (\(settings.symbol, privacy: .public)) has no modifiers")
            return false
        }
        var ref: EventHotKeyRef?
        let keyID = EventHotKeyID(signature: Self.hotkeySignature, id: id)
        let result = RegisterEventHotKey(settings.keyCode, settings.carbonModifiers, keyID, GetApplicationEventTarget(), 0, &ref)
        if result == noErr, let ref {
            registeredHotkeys[id] = ref
            failedHotkeyIDs.remove(id)
            return true
        }
        failedHotkeyIDs.insert(id)
        Self.hotkeyLogger.error("RegisterEventHotKey failed for id=\(id, privacy: .public) \(settings.symbol, privacy: .public) status=\(result, privacy: .public)")
        return false
    }

    private func updateStatusMenuHotkeys() {
        invalidateStatusMenu()
        applyHotkey(model.clipboardHotkey, to: clipboardMenuItem)
        applyHotkey(model.clipboardTranslateHotkey, to: clipboardTranslateMenuItem)
        applyHotkey(model.selectionTranslateHotkey, to: selectionTranslateMenuItem)
        applyHotkey(model.variableNamingHotkey, to: variableNameMenuItem)
    }

    private func rebindHotkeys() {
        guard !hotkeyCaptureState.isCapturing else {
            unregisterAllHotkeys()
            return
        }
        registerHotkeys()
    }

    private func setHotkeyCaptureActive(token: UUID, active: Bool) {
        if active {
            if hotkeyCaptureState.begin(token) {
                hotkeyRecoveryTask?.cancel()
                hotkeyRecoveryTask = nil
                unregisterAllHotkeys()
            }
        } else {
            if hotkeyCaptureState.end(token) {
                registerHotkeys()
            }
        }
    }

    private func forceEndHotkeyCapture() {
        let wasCapturing = hotkeyCaptureState.resetAll()
        if wasCapturing {
            NotificationCenter.default.post(name: .nookboxCancelHotkeyRecording, object: nil)
            registerHotkeys()
        } else if registeredHotkeys.isEmpty && eventHandler != nil {
            registerHotkeys()
        }
    }

    private func showEditorWindowInternal() {
        overlayWindow?.orderOut(nil)
        model.activeEditor = "editor"
        if editorWindow == nil {
            let panel = CaptureEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 760),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            panel.title = "Trove · \(L("快速编辑"))"
            panel.toolbar = nil
            panel.tabbingMode = .disallowed
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.isMovableByWindowBackground = true
            panel.appearance = model.appearanceMode.nsAppearance
            panel.backgroundColor = Palette.nsWindowBackground
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.contentView = NSHostingView(
                rootView: CaptureEditorView(model: model)
                    .environment(\.locale, model.appLanguage.locale)
            )
            panel.center()
            editorWindow = panel
        }
        let text = model.isTextWorkspace
        if text { hideSettingsWindowIfUnpinned() }
        let hasImageTranslation = text && model.editorMode != .recognition && model.image != nil
        editorWindow.title = model.editorMode == .recognition ? "Trove · \(L("文字识别"))" :
            (hasImageTranslation ? "Trove · \(L("截图翻译"))" :
                (text ? "Trove · \(L("翻译"))" : "Trove · \(L("快速编辑"))"))
        editorWindow.minSize = text ? NSSize(width: model.editorMode == .recognition ? 640 : 660,
                                             height: model.editorMode == .recognition ? 460 : 420) :
            NSSize(width: AnnotationToolbar.minimumWidth, height: 400)
        editorWindow.setContentSize(text ? NSSize(width: (model.editorMode == .recognition || hasImageTranslation) ? 940 : 860,
                                                  height: (model.editorMode == .recognition || hasImageTranslation) ? 600 : 520) :
            NSSize(width: 980, height: 760))
        editorWindow.center()
        presentManagedWindow(editorWindow, pinned: false)
    }

    @objc private func showFloatingEditor() {
        guard let image = model.image else { return }
        dismissManagedWindow(editorWindow)
        if model.draftImage != nil, model.captureRect != nil, let screenRegionEditor {
            model.activeEditor = "overlay"
            overlayWindow = screenRegionEditor.window
            screenRegionEditor.show()
            return
        }
        let screen = editorWindow?.screen ?? NSScreen.main
        let available = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: min(800, image.size.width), height: min(500, image.size.height))
        showCaptureOverlay(image: image, rect: CGRect(x: available.midX - size.width / 2,
                                                      y: available.midY - size.height / 2,
                                                      width: size.width, height: size.height))
    }

    private func hideEditorWindow(releaseContent: Bool = false) {
        dismissManagedWindow(editorWindow)
        if releaseContent, model.draftImage == nil {
            editorWindow?.delegate = nil
            editorWindow?.contentView = nil
            editorWindow = nil
        }
    }

    private func beginSelection(translate: Bool, recognizeOnly: Bool = false, copyToClipboardOnly: Bool = false) {
        screenColorPicker.cancel(notify: false)
        preparedCapture = nil
        regionAction?.cancel()
        regionAction = nil
        cancelRecording()
        captureController?.cancel()
        let targetApp = captureTargetApplicationForSelection()
        let hideBackgroundSettingsAfterCapture = targetApp != nil
        let ownCapturable = visibleOwnCapturableWindows()
        let previousOwnKeyWindow: NSWindow? = targetApp == nil
            ? ownCapturable.first(where: { $0 === NSApp.keyWindow })
            : nil
        let floatingOwnIDs = capturableOwnFloatingWindowIDs(from: ownCapturable)
        let wasEditorVisible = editorWindow?.isVisible == true
        let wasOverlayVisible = overlayWindow?.isVisible == true
        let restoreWindows = { [weak self] in
            guard let self else { return }
            if wasEditorVisible, let editor = self.editorWindow {
                self.presentManagedWindow(editor, pinned: false)
            }
            if wasOverlayVisible {
                if let regionEditor = self.screenRegionEditor {
                    regionEditor.show()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    self.overlayWindow?.makeKeyAndOrderFront(nil)
                }
            }
            if !wasEditorVisible && !wasOverlayVisible,
               let previousOwnKeyWindow, previousOwnKeyWindow.isVisible {
                previousOwnKeyWindow.makeKeyAndOrderFront(nil)
            }
        }
        let excludedIDs = captureExcludedChromeWindowIDs()
        closeQRCodeResult()
        hideEditorWindow()
        if let regionEditor = screenRegionEditor {
            regionEditor.hide()
        } else {
            overlayWindow?.orderOut(nil)
        }
        let controller = SelectionCaptureController { [weak self] image, rect in
            guard let self else { return }
            if copyToClipboardOnly {
                self.model.activity = nil
                self.model.screenPermission.captureSucceeded()
                restoreWindows()
                if hideBackgroundSettingsAfterCapture { self.hideSettingsWindowIfUnpinned() }
                if !wasOverlayVisible && !wasEditorVisible {
                    self.restoreCaptureApplication()
                }
                self.runSilentOCRCapture(image, anchorRect: rect)
                return
            }
            if hideBackgroundSettingsAfterCapture { self.hideSettingsWindowIfUnpinned() }
            self.model.activity = nil
            self.model.acceptImage(image, title: "截图 \(Date().formatted(.dateTime.hour().minute()))",
                                   translate: translate, recognizeOnly: recognizeOnly, inlineRect: rect)
        } onCancel: { [weak self] in
            self?.model.captureCancelled()
            restoreWindows()
        } onError: { [weak self] error in
            restoreWindows()
            self?.model.captureFailed(error)
        }
        captureController = controller
        if !translate && !recognizeOnly {
            controller.onScreenSelected = { [weak self] snapshot, screen, rect, isolatedWindowImage in
                guard let self else { return }
                let local = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                guard let image = isolatedWindowImage ?? CaptureSelectionGeometry.crop(snapshot, rect: local, displaySize: screen.frame.size) else {
                    restoreWindows()
                    self.model.captureFailed(CaptureFailure.invalidSelection)
                    return
                }
                if hideBackgroundSettingsAfterCapture { self.hideSettingsWindowIfUnpinned() }
                self.preparedCapture = (snapshot, screen)
                self.model.activity = nil
                self.model.acceptImage(image, title: "截图 \(Date().formatted(.dateTime.hour().minute()))", inlineRect: rect)
            }
        }
        controller.targetApplication = targetApp
        controller.shouldRestoreExternalFocusBeforeFreeze = (wasEditorVisible || wasOverlayVisible)
        controller.initiallyExcludedWindowIDs = excludedIDs
        controller.capturableOwnFloatingWindowIDs = floatingOwnIDs
        captureReturnApplication = controller.targetApplication
        captureReturnOwnWindow = previousOwnKeyWindow
        controller.begin()
    }

    /// Runs OCR in the background for the `ocrCaptureHotkey` shortcut without
    /// opening the OCR window, copying the recognized text straight to the
    /// clipboard and displaying a compact floating confirmation HUD.
    private func runSilentOCRCapture(_ image: NSImage, anchorRect: CGRect) {
        silentOCRTask?.cancel()
        guard let cgImage = image.cgImageValue else {
            ocrToast.show(kind: .error, message: L("无法读取截图画面"), near: anchorRect, autoHideSeconds: 2.6)
            return
        }
        let recognize = model.recognizeText(in:)
        ocrToast.show(kind: .loading, message: L("正在识别文字…"), near: anchorRect, autoHideSeconds: nil)
        silentOCRTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let text = try await recognize(cgImage).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !Task.isCancelled else { return }
                self.silentOCRTask = nil
                guard !text.isEmpty else {
                    self.model.notice = L("未识别到文字")
                    self.ocrToast.show(kind: .info, message: L("未识别到文字"), near: anchorRect, autoHideSeconds: 2.0)
                    return
                }
                try self.clipboard.copyText(text)
                let summary = String(format: L("已复制识别文字（%d 字）"), text.count)
                self.model.notice = summary
                self.ocrToast.show(kind: .success, message: summary, near: anchorRect, autoHideSeconds: 2.0)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.silentOCRTask = nil
                let message = "\(L("识别失败："))\(error.localizedDescription)"
                self.model.notice = message
                self.ocrToast.show(kind: .error, message: message, near: anchorRect, autoHideSeconds: 3.0)
            }
        }
    }

    private var isCaptureSessionActive: Bool {
        captureController?.isActive == true ||
        overlayWindow?.isVisible == true ||
        recordingSession != nil ||
        scrollCapture != nil
    }

    private func captureExcludedChromeWindowIDs() -> Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        for candidate in [editorWindow, overlayWindow, qrCodePanel] {
            if let candidate, candidate.isVisible {
                ids.insert(CGWindowID(candidate.windowNumber))
            }
        }
        return ids
    }

    /// Visible user-facing NookBox windows and panels that should stay on screen
    /// (rather than being dismissed by activating a background app) when the
    /// user triggers a screenshot, OCR, translation, or recording while using them.
    private func visibleOwnCapturableWindows() -> [NSWindow] {
        var candidates: [NSWindow?] = [
            window, toolboxWindow, quickActionsWindow, quickToolWindow,
            clipboardWindow, selectionTranslationPanel, finderActions.window,
            statusPanel
        ]
        candidates.append(contentsOf: pinnedWindows)
        candidates.append(contentsOf: Array(pluginWindows.values))
        return candidates.compactMap { candidate in
            guard let candidate, candidate.isVisible else { return nil }
            return candidate
        }
    }

    private func capturableOwnFloatingWindowIDs(from visibleWindows: [NSWindow]? = nil) -> Set<CGWindowID> {
        let source = visibleWindows ?? visibleOwnCapturableWindows()
        return Set(source.compactMap { candidate in
            candidate.level.rawValue > NSWindow.Level.normal.rawValue
                ? CGWindowID(candidate.windowNumber)
                : nil
        })
    }

    private func hasVisibleOwnCapturableWindow() -> Bool {
        !visibleOwnCapturableWindows().isEmpty
    }

    /// Returns the external app that should keep focus during capture, or nil
    /// when the user is actively viewing a NookBox window (such as Launcher,
    /// Clipboard, Selection Translation, Settings, Toolbox, or Pinned Images)
    /// so that window stays in front and can be captured directly.
    private func captureTargetApplicationForSelection() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        // When NookBox runs with `.accessory` policy (e.g. only Launcher,
        // Selection Translation, or Pinned Images are visible), NSApp.isActive
        // is true while NSWorkspace.frontmostApplication still reports the last
        // regular app. Check NSApp.isActive first so we keep NookBox in front.
        let ownAppIsActive = NSApp.isActive || front?.processIdentifier == ownPID
        if CaptureSelectionGeometry.shouldKeepOwnAppActiveForSelection(
            frontmostIsOwnApp: ownAppIsActive,
            hasVisibleOwnCapturableWindow: hasVisibleOwnCapturableWindow()
        ) {
            return nil
        }
        if let front, front.processIdentifier != ownPID { return front }
        return lastExternalApplication
    }

    private func captureTargetApplication() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier { return front }
        return lastExternalApplication
    }

    private func useCurrentRegion(_ rect: CGRect?, action: @escaping (NSScreen, CGRect, CGRect) -> Void) -> Bool {
        guard let rect, let screen = NSScreen.screens.first(where: { $0.frame.contains(rect) }) else { return false }
        let local = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        regionAction?.cancel()
        captureReturnApplication?.activate(options: [])
        model.activity = "正在准备选区…"
        regionAction = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            regionAction = nil
            action(screen, local, rect)
        }
        return true
    }

    private func showCaptureOverlay(image: NSImage, rect: NSRect) {
        model.activeEditor = "overlay"
        if let preparedCapture {
            self.preparedCapture = nil
            let previousOverlay = overlayWindow
            let previousEditor = screenRegionEditor
            let controller = ScreenRegionEditorController(snapshot: preparedCapture.snapshot,
                screen: preparedCapture.screen, selection: rect, model: model)
            screenRegionEditor = controller
            overlayWindow = controller.window
            controller.show()
            if previousEditor?.window !== controller.window { previousEditor?.teardown() }
            if let previousOverlay, previousOverlay !== controller.window,
               previousOverlay !== previousEditor?.window {
                previousOverlay.alphaValue = 0
                previousOverlay.orderOut(nil)
                CATransaction.flush()
                DispatchQueue.main.async {
                    previousOverlay.contentView = nil
                }
            }
            return
        }
        screenRegionEditor?.teardown()
        screenRegionEditor = nil
        overlayWindow?.orderOut(nil)
        overlayWindow?.contentView = nil
        let screen = NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main
        let available = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 800)
        // Keep the single-row annotation controls visible without introducing a second row.
        let displayWidth = min(available.width - 24,
                               max(AnnotationToolbar.minimumWidth, min(rect.width + 24, 1000)))
        let displayHeight = min(max(210, rect.height), max(210, available.height - 280))
        let baseHeight = displayHeight + 72
        let panel = CaptureEditorWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: displayWidth, height: baseHeight)),
                             styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        panel.title = "Trove · \(L("悬浮编辑"))"
        panel.minSize = NSSize(width: min(AnnotationToolbar.minimumWidth, available.width - 24), height: 260)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .floating
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(
            rootView: CaptureEditorView(model: model, floating: true)
                .environment(\.locale, model.appLanguage.locale)
        )
        panel.setFrameOrigin(CGPoint(x: available.midX - displayWidth / 2, y: available.midY - baseHeight / 2))
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        overlayWindow = panel
    }

    private func beginRecording(_ format: RecordingFormat, region: CGRect? = nil) {
        guard recordingSession == nil, recordingClipboardTask == nil else { return }
        screenColorPicker.cancel(notify: false)
        captureController?.cancel()
        let targetApp = captureTargetApplicationForSelection()
        let ownCapturable = visibleOwnCapturableWindows()
        let previousOwnKeyWindow: NSWindow? = targetApp == nil
            ? ownCapturable.first(where: { $0 === NSApp.keyWindow })
            : nil
        let floatingOwnIDs = capturableOwnFloatingWindowIDs(from: ownCapturable)
        let excludedIDs = captureExcludedChromeWindowIDs()
        let wasEditorVisible = editorWindow?.isVisible == true
        let wasOverlayVisible = overlayWindow?.isVisible == true
        let restore = { [weak self] in
            guard let self else { return }
            if wasEditorVisible, let editor = self.editorWindow {
                self.presentManagedWindow(editor, pinned: false)
            }
            if wasOverlayVisible {
                if let regionEditor = self.screenRegionEditor {
                    regionEditor.show()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    self.overlayWindow?.makeKeyAndOrderFront(nil)
                }
            }
            if !wasEditorVisible && !wasOverlayVisible,
               let previousOwnKeyWindow, previousOwnKeyWindow.isVisible {
                previousOwnKeyWindow.makeKeyAndOrderFront(nil)
            }
        }
        model.activity = "拖动选择\(format.title)录制区域 · Esc 取消"
        closeQRCodeResult()
        hideEditorWindow()
        if let regionEditor = screenRegionEditor {
            regionEditor.hide()
        } else {
            overlayWindow?.orderOut(nil)
        }
        if useCurrentRegion(region, action: { [weak self] screen, local, global in
            self?.startRecording(screen: screen, local: local, global: global, format: format, autoStart: true)
        }) { return }
        let controller = SelectionCaptureController(onComplete: { _, _ in }, onCancel: { [weak self] in
            self?.model.activity = nil
            self?.model.notice = "已取消录制区域选择"
            restore()
        }, onError: { [weak self] error in
            self?.model.captureFailed(error)
            restore()
        })
        controller.onRegionSelected = { [weak self] screen, local, global in
            self?.startRecording(screen: screen, local: local, global: global, format: format)
        }
        captureController = controller
        controller.targetApplication = targetApp
        controller.shouldRestoreExternalFocusBeforeFreeze = (wasEditorVisible || wasOverlayVisible)
        controller.initiallyExcludedWindowIDs = excludedIDs
        controller.capturableOwnFloatingWindowIDs = floatingOwnIDs
        captureReturnApplication = controller.targetApplication
        captureReturnOwnWindow = previousOwnKeyWindow
        controller.begin()
    }

    private func beginScrollCapture(_ mode: ScrollCaptureMode, region: CGRect? = nil) {
        guard scrollCapture == nil, recordingSession == nil, recordingClipboardTask == nil else { return }
        if mode == .automatic && !CGPreflightPostEventAccess() {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L("自动滚动需要辅助功能权限")
            alert.informativeText = L("自动长截图需要向选中窗口发送滚轮操作。手动长截图只需已有的屏幕访问权限。")
            alert.addButton(withTitle: L("使用手动长截图"))
            alert.addButton(withTitle: L("请求自动滚动权限"))
            alert.addButton(withTitle: L("取消"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: beginScrollCapture(.manual, region: region)
            case .alertSecondButtonReturn:
                if CGRequestPostEventAccess() { beginScrollCapture(.automatic, region: region) }
                else {
                    PermissionDragCompanionController.shared.arm(for: .accessibility)
                    model.notice = L("请在系统提示中点击「打开系统设置」并允许 Trove，再选择自动长截图。")
                }
            default: break
            }
            return
        }
        screenColorPicker.cancel(notify: false)
        captureController?.cancel()
        if model.draftImage != nil { model.discardDraft(restoreFocus: false) }
        model.activity = "选择长截图区域"
        let targetApp = captureTargetApplicationForSelection()
        let ownCapturable = visibleOwnCapturableWindows()
        let previousOwnKeyWindow: NSWindow? = targetApp == nil
            ? ownCapturable.first(where: { $0 === NSApp.keyWindow })
            : nil
        let floatingOwnIDs = capturableOwnFloatingWindowIDs(from: ownCapturable)
        let excludedIDs = captureExcludedChromeWindowIDs()
        let wasEditorVisible = editorWindow?.isVisible == true
        let wasOverlayVisible = overlayWindow?.isVisible == true
        let restore = { [weak self] in
            guard let self else { return }
            if wasEditorVisible, let editor = self.editorWindow {
                self.presentManagedWindow(editor, pinned: false)
            }
            if wasOverlayVisible {
                if let regionEditor = self.screenRegionEditor {
                    regionEditor.show()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    self.overlayWindow?.makeKeyAndOrderFront(nil)
                }
            }
            if !wasEditorVisible && !wasOverlayVisible,
               let previousOwnKeyWindow, previousOwnKeyWindow.isVisible {
                previousOwnKeyWindow.makeKeyAndOrderFront(nil)
            }
        }
        closeQRCodeResult()
        hideEditorWindow()
        if let regionEditor = screenRegionEditor {
            regionEditor.hide()
        } else {
            overlayWindow?.orderOut(nil)
        }
        if useCurrentRegion(region, action: { [weak self] screen, local, global in
            self?.startScrollCapture(mode, screen: screen, local: local, global: global, restore: {})
        }) { return }
        let selection = SelectionCaptureController(onComplete: { _, _ in }, onCancel: { [weak self] in
            self?.model.activity = nil
            restore()
        }, onError: { [weak self] error in
            restore()
            self?.model.captureFailed(error)
        })
        selection.onRegionSelected = { [weak self] screen, local, global in
            self?.startScrollCapture(mode, screen: screen, local: local, global: global, restore: restore)
        }
        captureController = selection
        selection.targetApplication = targetApp
        selection.initiallyExcludedWindowIDs = excludedIDs
        selection.capturableOwnFloatingWindowIDs = floatingOwnIDs
        captureReturnApplication = selection.targetApplication
        captureReturnOwnWindow = previousOwnKeyWindow
        selection.begin()
    }

    private func startScrollCapture(_ mode: ScrollCaptureMode, screen: NSScreen, local: CGRect,
                                    global: CGRect, restore: @escaping () -> Void) {
        let capture = ScrollCaptureController(mode: mode)
        scrollCapture = capture
        model.activity = mode.title
        capture.onComplete = { [weak self] image in
            guard let self else { return }
            self.closeScrollCapture()
            self.model.acceptImage(image, title: "长截图 \(Date().formatted(.dateTime.hour().minute()))",
                                   inlineRect: global, presentEditor: false)
            self.model.confirmDraft()
        }
        capture.onCancel = { [weak self] in
            self?.closeScrollCapture()
            self?.model.notice = "已取消长截图"
            restore()
        }
        capture.onError = { [weak self] error in
            self?.closeScrollCapture()
            restore()
            self?.model.captureFailed(error)
        }
        let scrollOverlayLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        let border = NSWindow(contentRect: global, styleMask: [.borderless], backing: .buffered, defer: false)
        border.backgroundColor = .clear
        border.isOpaque = false
        border.ignoresMouseEvents = true
        border.level = scrollOverlayLevel
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.contentView = NSHostingView(rootView: ScrollCaptureRegionBorderView())
        border.orderFront(nil)
        scrollBorder = border
        let visible = screen.visibleFrame
        let panelSize = CGSize(width: 260, height: min(560, visible.height - 24))
        let panel = ScrollCapturePanel(contentRect: CGRect(origin: .zero, size: panelSize),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Trove · \(L(mode.title))"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.level = scrollOverlayLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = QRCodeHostingView(
            rootView: ScrollCaptureStatusView(capture: capture)
                .environment(\.locale, AppLanguage.stored.locale)
        )
        let sideX = global.maxX + 8 + panelSize.width <= visible.maxX ? global.maxX + 8 :
            (global.minX - panelSize.width - 8 >= visible.minX ? global.minX - panelSize.width - 8 :
                visible.maxX - panelSize.width - 8)
        panel.setFrameOrigin(CGPoint(x: sideX, y: max(visible.minY + 8, min(global.maxY - panelSize.height,
                                                                          visible.maxY - panelSize.height - 8))))
        // Keep the finish control reachable even while the target app remains active.
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        scrollPanel = panel
        let keyID = EventHotKeyID(signature: OSType(0x53484747), id: 3)
        RegisterEventHotKey(53, 0, keyID, GetApplicationEventTarget(), 0, &scrollEscapeHotkey)
        let excluded = Set([border, panel].map { CGWindowID($0.windowNumber) })
        capture.start(screen: screen, local: local, global: global, excludingWindowIDs: excluded)
    }

    private func closeScrollCapture() {
        if let scrollEscapeHotkey { UnregisterEventHotKey(scrollEscapeHotkey) }
        scrollEscapeHotkey = nil
        scrollPanel?.orderOut(nil)
        scrollPanel?.contentView = nil
        scrollPanel = nil
        scrollBorder?.orderOut(nil)
        scrollBorder?.contentView = nil
        scrollBorder = nil
        scrollCapture = nil
        model.activity = nil
        scheduleMemoryTrim()
    }

    private func startRecording(screen: NSScreen, local: CGRect, global: CGRect, format: RecordingFormat, autoStart: Bool = false) {
        let targetApplication = captureReturnApplication
        let recorder = ScreenRecorder()
        let session = RecordingSession(format: format)
        let annotations = RecordingAnnotationState()
        self.recorder = recorder
        recordingSession = session
        recordingAnnotationState = annotations
        model.activity = "录制区域已选中"
        recorder.onStarted = { [weak self] in
            guard let self, self.recordingSession === session else { return }
            session.didStart()
            self.model.screenPermission.captureSucceeded()
            self.model.activity = "正在录制\(format.title)"
        }
        recorder.onPaused = { [weak self] in
            guard let self, self.recordingSession === session else { return }
            session.didPause()
            self.model.activity = "录制已暂停"
        }
        recorder.onFinished = { [weak self] result in
            guard let self, self.recordingSession === session, !session.cancelled else {
                recorder.discardTemporaryMovie()
                return
            }
            self.recordingBorder?.orderOut(nil)
            self.recordingAnnotationOverlay?.window.orderOut(nil)
            self.model.activity = nil
            switch result {
            case .success(let url):
                session.didFinish(url)
                _ = session.requestConfirmation()
                self.commitRecording(session)
            case .failure(let error):
                self.cancelRecording()
                if ScreenCaptureService.isPermissionError(error) { self.model.captureFailed(error) }
                else { self.model.errorMessage = "录制失败：\(error.localizedDescription)"; self.showWorkspace() }
            }
        }
        // Transparent drawing overlay covering the recording region. Intentionally
        // NOT excluded from SCContentFilter so live pen/arrow/shape strokes are
        // captured directly into the recorded video/GIF.
        let annotationOverlay = RecordingAnnotationController(frame: global, state: annotations)
        annotationOverlay.show()
        recordingAnnotationOverlay = annotationOverlay

        let border = NSWindow(contentRect: global, styleMask: [.borderless], backing: .buffered, defer: false)
        border.backgroundColor = .clear
        border.isOpaque = false
        border.ignoresMouseEvents = true
        border.level = .floating
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.contentView = NSHostingView(rootView: Rectangle().stroke(Color.red.opacity(0.8), lineWidth: 3).padding(1))
        border.orderFront(nil)
        recordingBorder = border

        let initialWidth: CGFloat = format == .video ? 430 : 374
        let bar = ScrollCapturePanel(contentRect: CGRect(x: 0, y: 0, width: initialWidth, height: 42),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bar.title = "Trove · \(L("录制"))"
        bar.backgroundColor = .clear
        bar.isOpaque = false
        bar.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        bar.isMovableByWindowBackground = true
        bar.hidesOnDeactivate = false
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        bar.contentView = QRCodeHostingView(rootView: RecordingStatusView(
            session: session,
            recorder: recorder,
            annotations: annotations,
            onOpenMicrophoneSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            },
            onStart: { [weak self] in
                self?.runRecording(recorder, session: session, screen: screen, local: local,
                                   targetApplication: targetApplication)
            },
            onPause: { [weak self] in
                guard let self, self.recordingSession === session else { return }
                if session.phase == .paused {
                    self.runRecording(recorder, session: session, screen: screen, local: local,
                                      targetApplication: targetApplication, resume: true)
                } else if session.pause() {
                    self.model.activity = "正在暂停录制…"
                    Task { await recorder.pause() }
                }
            },
            onToggleSystemAudio: { [weak self] in
                self?.toggleRecordingSystemAudio(recorder: recorder, session: session)
            },
            onToggleMicrophone: { [weak self] in
                self?.toggleRecordingMicrophone(recorder: recorder, session: session)
            },
            onConfirm: { [weak self] in self?.confirmRecording() },
            onCancel: { [weak self] in self?.cancelRecording() },
            onPreferredSizeChange: { [weak bar] size in
                guard let bar else { return }
                let current = bar.frame
                guard abs(current.width - size.width) > 0.5 || abs(current.height - size.height) > 0.5 else { return }
                let visibleFrame = bar.screen?.visibleFrame ?? screen.visibleFrame
                let topEdge = current.maxY
                let x = min(max(visibleFrame.minX + 8, current.midX - size.width / 2),
                            max(visibleFrame.minX + 8, visibleFrame.maxX - size.width - 8))
                let rawY = topEdge - size.height
                let y = min(max(visibleFrame.minY + 8, rawY),
                            max(visibleFrame.minY + 8, visibleFrame.maxY - size.height - 8))
                bar.setFrame(CGRect(x: x, y: y, width: size.width, height: size.height), display: true)
            })
            .environment(\.locale, AppLanguage.stored.locale))
        let visible = screen.visibleFrame
        let y = global.minY - 46 >= visible.minY ? global.minY - 46 : min(visible.maxY - 46, global.maxY + 4)
        bar.setFrameOrigin(CGPoint(x: max(visible.minX + 8, min(global.midX - initialWidth / 2, visible.maxX - initialWidth - 8)), y: y))
        bar.makeKeyAndOrderFront(nil)
        recordingWindow = bar
        let keyID = EventHotKeyID(signature: OSType(0x53484747), id: 4)
        RegisterEventHotKey(53, 0, keyID, GetApplicationEventTarget(), 0, &recordingEscapeHotkey)
        if autoStart { runRecording(recorder, session: session, screen: screen, local: local, targetApplication: targetApplication) }
    }

    private func toggleRecordingSystemAudio(recorder: ScreenRecorder, session: RecordingSession) {
        guard recordingSession === session, session.format == .video else { return }
        session.audioNotice = nil
        var next = recorder.audioOptions
        next.captureSystemAudio.toggle()
        next.save()
        Task { await recorder.updateAudioOptions(next) }
    }

    private func toggleRecordingMicrophone(recorder: ScreenRecorder, session: RecordingSession) {
        guard recordingSession === session, session.format == .video else { return }
        var next = recorder.audioOptions
        if next.captureMicrophone {
            session.audioNotice = nil
            next.captureMicrophone = false
            next.save()
            Task { await recorder.updateAudioOptions(next) }
            return
        }
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            session.audioNotice = nil
            next.captureMicrophone = true
            next.save()
            Task { await recorder.updateAudioOptions(next) }
        case .notDetermined:
            Task { @MainActor [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                guard let self, self.recordingSession === session else { return }
                if granted {
                    session.audioNotice = nil
                    var updated = recorder.audioOptions
                    updated.captureMicrophone = true
                    updated.save()
                    await recorder.updateAudioOptions(updated)
                } else {
                    session.audioNotice = L("需要麦克风权限才能录制人声")
                }
            }
        case .denied, .restricted:
            session.audioNotice = L("需要麦克风权限才能录制人声")
        @unknown default:
            session.audioNotice = L("需要麦克风权限才能录制人声")
        }
    }

    private func runRecording(_ recorder: ScreenRecorder, session: RecordingSession, screen: NSScreen, local: CGRect,
                              targetApplication: NSRunningApplication?, resume: Bool = false) {
        guard recordingSession === session, resume ? session.resume() : session.begin() else { return }
        model.activity = "正在启动\(session.format.title)录制…"
        recordingStartup = Task {
            do {
                if session.format == .video, recorder.audioOptions.captureMicrophone,
                   AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                }
                targetApplication?.activate(options: [])
                try await Task.sleep(for: .milliseconds(400))
                if resume { try await recorder.resume() }
                else {
                    let excluded = Set([self.recordingBorder, self.recordingWindow]
                        .compactMap { $0 }
                        .map { CGWindowID($0.windowNumber) })
                    try await recorder.start(
                        screen: screen,
                        selection: local,
                        format: session.format,
                        audioOptions: recorder.audioOptions,
                        excludingWindowIDs: excluded
                    )
                }
            }
            catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, self.recordingSession === session else { return }
                self.cancelRecording()
                if ScreenCaptureService.isPermissionError(error) { self.model.captureFailed(error) }
                else { self.model.errorMessage = "无法开始录制：\(error.localizedDescription)" }
                self.showWorkspace()
            }
        }
    }

    private func stopRecording() {
        guard let recorder, let session = recordingSession, session.stop() else { return }
        Task { await recorder.stop() }
    }

    private func confirmRecording() {
        guard let session = recordingSession, session.requestConfirmation() else { return }
        if session.movieURL != nil { commitRecording(session) }
        else { stopRecording() }
    }

    private func commitRecording(_ session: RecordingSession) {
        guard recordingSession === session, let url = session.movieURL, session.beginCopy() else { return }
        // Committing is the end of the recording UI. Keep the copy task alive,
        // but remove the control bar immediately instead of flashing a status row.
        recordingWindow?.orderOut(nil)
        recordingBorder?.orderOut(nil)
        recordingAnnotationOverlay?.close()
        recordingAnnotationOverlay = nil
        recordingAnnotationState = nil
        publishRecording(url, format: session.format, session: session)
    }

    private func showRecordingReview(_ session: RecordingSession) {
        guard recordingSession === session, let bar = recordingWindow else { return }
        var frame = bar.frame
        let visible = bar.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ??
            CGRect(x: 0, y: 0, width: 1000, height: 800)
        frame.size = CGSize(width: 560, height: 390)
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        bar.setFrame(frame, display: true)
        bar.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func cancelRecording() {
        guard let session = recordingSession else { return }
        session.cancel()
        recordingStartup?.cancel()
        recordingClipboardTask?.cancel()
        if let recorder { Task { await recorder.cancel() } }
        closeRecordingWindows()
        model.notice = "已取消录制，未保存文件"
    }

    private func closeRecordingWindows() {
        if let recordingEscapeHotkey { UnregisterEventHotKey(recordingEscapeHotkey) }
        recordingEscapeHotkey = nil
        recordingStartup = nil
        recordingWindow?.orderOut(nil)
        recordingWindow?.contentView = nil
        recordingWindow = nil
        recordingBorder?.orderOut(nil)
        recordingBorder?.contentView = nil
        recordingBorder = nil
        recordingAnnotationOverlay?.close()
        recordingAnnotationOverlay = nil
        recordingAnnotationState = nil
        recordingSession = nil
        recorder = nil
        model.activity = nil
        scheduleMemoryTrim()
    }

    @objc private func copyLastRecording() {
        guard let pending = pendingRecordings.first else { return }
        copyRecordingToClipboard(pending)
    }

    private func copyRecordingToClipboard(_ pending: RecordingDraft) {
        guard !model.isBusy, recordingClipboardTask == nil else { return }
        publishRecording(pending.url, format: pending.format)
    }

    private func publishRecording(_ source: URL, format: RecordingFormat, session: RecordingSession? = nil) {
        guard recordingClipboardTask == nil else { return }
        model.activity = format == .gif ? "正在生成 GIF 并复制…" : "正在复制视频…"
        let currentRecorder = recorder
        recordingClipboardTask = Task { @MainActor in
            var destination: URL?
            var published = false
            defer {
                if let destination, !published { clipboard.discardUnpublishedMedia(destination) }
                recordingClipboardTask = nil
                if session == nil { model.activity = nil }
            }
            do {
                let output = try clipboard.makeMediaURL(fileExtension: format.fileExtension)
                destination = output
                if format == .gif { try await RecordingExport.gif(from: source, to: output) }
                else {
                    try await Task.detached(priority: .userInitiated) {
                        try Task.checkCancellation()
                        let cloned = source.path.withCString { sourcePath in
                            output.path.withCString { outputPath in
                                clonefile(sourcePath, outputPath, 0)
                            }
                        }
                        if cloned != 0 {
                            try FileManager.default.copyItem(at: source, to: output)
                        }
                    }.value
                }
                try Task.checkCancellation()
                if let session {
                    guard recordingSession === session, !session.cancelled else { return }
                }
                try clipboard.copyMedia(output)
                published = true
                if let session {
                    session.didCommit()
                    currentRecorder?.discardTemporaryMovie()
                    closeRecordingWindows()
                    restoreCaptureApplication()
                }
                model.notice = "已复制\(format.title)到剪贴板，可按 ⌘V 粘贴。"
            } catch is CancellationError {
                return
            } catch {
                if let session, recordingSession === session, !session.cancelled {
                    model.activity = nil
                    session.failCopy(error)
                    showRecordingReview(session)
                } else if session == nil {
                    clipboard.reportCopyError(error)
                    model.notice = "复制录制失败：\(error.localizedDescription)"
                }
            }
        }
    }

    /// Pins an image. With a capture rect (global points) the pin lands exactly
    /// where the region was taken, at 100%, as Snipaste and PixPin do.
    private func pin(_ image: NSImage, at captureRect: CGRect?) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let ratio = image.size.height / image.size.width
        let screen = captureRect.flatMap { rect in
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) } ??
                NSScreen.screens.first { $0.frame.intersects(rect) }
        } ?? NSScreen.main
        let frame: CGRect
        let baseWidth: CGFloat
        if let captureRect, let screen {
            frame = CaptureSelectionGeometry.clamped(captureRect, to: screen.frame)
            baseWidth = captureRect.width
        } else {
            // Rendered images are measured in pixels; show them at their
            // actual size, capped to fit the screen.
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 750)
            let scale = max(1, screen?.backingScaleFactor ?? 2)
            let natural = CGSize(width: image.size.width / scale, height: image.size.height / scale)
            let fit = min(1, visible.width * 0.6 / natural.width, visible.height * 0.6 / natural.height)
            let size = CGSize(width: max(40, natural.width * fit), height: max(40, natural.width * fit) * ratio)
            frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
            baseWidth = natural.width
        }
        let panel = PinnedPanel(contentRect: frame,
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        func title(for width: CGFloat) -> String {
            "Trove · \(L("贴图")) · \(Int((width / max(1, baseWidth) * 100).rounded()))%"
        }
        panel.title = title(for: frame.width)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self
        let view = PinnedImageView(image: image)
        view.onZoom = { [weak panel] scale, anchor in
            guard let panel else { return }
            Self.resizePinnedWindow(panel, imageAspectRatio: ratio, scale: scale, anchor: anchor)
            panel.title = title(for: panel.contentRect(forFrameRect: panel.frame).width)
        }
        view.onCopy = { [weak self] in _ = try? self?.clipboard.copyImage(image) }
        view.onClose = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.closePinnedWindow(panel)
        }
        panel.contentView = view
        panel.contentAspectRatio = NSSize(width: image.size.width, height: image.size.height)
        panel.setFrame(frame, display: false)
        pinnedWindows.append(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }

    private func closePinnedWindow(_ target: NSWindow) {
        pinnedWindows.removeAll { $0 === target }
        target.orderOut(nil)
        target.close()
        if let remaining = pinnedWindows.last(where: { $0.isVisible }) {
            remaining.makeKeyAndOrderFront(nil)
            return
        }
        let otherWindows: [NSWindow?] = [
            window, finderActions.window, quickToolWindow, quickActionsWindow,
            toolboxWindow, clipboardWindow, selectionTranslationPanel,
            recordingWindow, scrollPanel, overlayWindow, editorWindow
        ]
        if !otherWindows.compactMap({ $0 }).contains(where: { $0.isVisible }),
           let external = lastExternalApplication,
           external.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            external.activate(options: [])
        }
    }

    private static func resizePinnedWindow(_ panel: NSWindow, imageAspectRatio: CGFloat,
                                           scale: CGFloat, anchor: CGPoint) {
        let currentContent = panel.contentRect(forFrameRect: panel.frame)
        guard currentContent.width > 0, currentContent.height > 0 else { return }
        let screen = panel.screen ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let chromeHeight = max(0, panel.frame.height - currentContent.height)
        let targetSize = PinnedWindowGeometry.resizedContentSize(
            current: currentContent.size,
            imageAspectRatio: imageAspectRatio,
            scale: scale,
            chromeHeight: chromeHeight,
            visibleFrameSize: visibleFrame.size
        )
        let frame = PinnedWindowGeometry.anchoredFrame(
            currentFrame: panel.frame,
            currentContentSize: currentContent.size,
            targetContentSize: targetSize,
            anchorInContent: anchor,
            chromeHeight: chromeHeight,
            visibleFrame: visibleFrame
        )
        panel.setFrame(frame, display: true)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if let settingsWindow = window, notification.object as? NSWindow === settingsWindow {
            forceEndHotkeyCapture()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        if closed === window {
            forceEndHotkeyCapture()
            DispatchQueue.main.async { [weak self] in
                self?.releaseSettingsWindowContent()
            }
        }
        pinnedWindows.removeAll { $0 === closed }
        if closed === editorWindow {
            model.closeEditor()
            if model.draftImage == nil {
                editorWindow?.delegate = nil
                editorWindow?.contentView = nil
                editorWindow = nil
            }
        }
        if closed === clipboardWindow {
            clipboardImagePickHandler = nil
            clipboard.isImagePickerMode = false
            clipboardWindow?.delegate = nil
            clipboardWindow?.contentView = nil
            clipboardWindow = nil
            clipboard.clearPreviewCache()
        }
        if closed === quickActionsWindow {
            quickActionsWindow?.delegate = nil
            quickActionsWindow?.contentView = nil
            quickActionsWindow = nil
        }
        if closed === toolboxWindow {
            if NSColorPanel.sharedColorPanelExists,
               NSColorPanel.shared.isVisible {
                NSColorPanel.shared.close()
            }
            PDFImageCodec.clearCache()
            toolboxWindow?.delegate = nil
            toolboxWindow?.contentView = nil
            toolboxWindow = nil
        }
        if let pluginWin = closed as? PluginWindow {
            pluginWindows.removeValue(forKey: pluginWin.pluginID)
            pluginSessions.removeValue(forKey: pluginWin.pluginID)
            pluginWin.contentView = nil
        } else if let closedID = pluginWindows.first(where: { $0.value === closed })?.key {
            if closedID == NativePluginID.pdf.rawValue {
                PDFImageCodec.clearCache()
            }
            pluginWindows.removeValue(forKey: closedID)
            pluginSessions.removeValue(forKey: closedID)
            closed.contentView = nil
            if closed is ToolboxPanel {
                ToolboxPanel.dismissColorPanelIfVisible()
            }
        }
        if openManagedWindows.remove(ObjectIdentifier(closed)) != nil {
            syncActivationPolicy()
        }
        scheduleMemoryTrim()
    }
}

private final class PinnedPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            close()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

private final class PinnedImageView: NSView {
    private let image: NSImage
    private var imageAlpha: CGFloat = 1
    private var isHovering = false
    private var trackingAreaReference: NSTrackingArea?
    private var drag = ManualWindowDrag()
    var onZoom: ((CGFloat, CGPoint) -> Void)?
    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?

    private lazy var closeButton: NSButton = controlButton(
        symbol: "xmark", label: L("关闭贴图"), action: #selector(closePinnedImage)
    )
    private lazy var opacityButton: NSButton = controlButton(
        symbol: "circle.lefthalf.filled", label: L("设置贴图透明度"), action: #selector(toggleOpacityControls)
    )
    private lazy var opacityLabel: NSTextField = {
        let label = NSTextField(labelWithString: "100%")
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        label.textColor = .white
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 30).isActive = true
        return label
    }()
    private lazy var opacitySlider: NSSlider = {
        let slider = NSSlider(value: 1, minValue: 0.2, maxValue: 1, target: self,
                              action: #selector(changeOpacity(_:)))
        slider.controlSize = .small
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 72).isActive = true
        slider.setAccessibilityLabel(L("贴图透明度"))
        return slider
    }()
    private lazy var opacityPanel: NSView = {
        let panel = NSView()
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        panel.layer?.cornerRadius = 9
        panel.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        panel.layer?.borderWidth = 1
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.isHidden = true
        let stack = NSStackView(views: [opacityLabel, opacitySlider])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
            panel.widthAnchor.constraint(equalToConstant: 124),
            panel.heightAnchor.constraint(equalToConstant: 34)
        ])
        return panel
    }()

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Trove · \(L("贴图"))")
        addSubview(closeButton)
        addSubview(opacityButton)
        addSubview(opacityPanel)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),
            opacityButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            opacityButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            opacityButton.widthAnchor.constraint(equalToConstant: 28),
            opacityButton.heightAnchor.constraint(equalToConstant: 28),
            opacityPanel.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 6),
            opacityPanel.trailingAnchor.constraint(equalTo: closeButton.trailingAnchor)
        ])
        updateControlVisibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The first click on a pin behind another app's window must start a
    /// drag instead of only activating NookBox.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            window?.close()
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityChildren() -> [Any]? {
        [closeButton, opacityButton, opacitySlider]
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // A small radius keeps the captured corners visible.
        let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: bounds, from: .zero, operation: .sourceOver,
                   fraction: imageAlpha, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.13).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func updateTrackingAreas() {
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaReference = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateControlVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateControlVisibility()
    }

    private var protectedControlRects: [CGRect] {
        var rects: [CGRect] = []
        if !opacityPanel.isHidden { rects.append(opacityPanel.frame) }
        if isHovering {
            rects.append(closeButton.frame)
            rects.append(opacityButton.frame)
        }
        return rects
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let controls = protectedControlRects
        if PinnedWindowGeometry.shouldCloseOnClick(
            clickCount: event.clickCount,
            modifiers: event.modifierFlags,
            point: point,
            protectedRects: controls
        ) {
            drag.end()
            closePinnedImage()
            return
        }
        guard !controls.contains(where: { $0.contains(point) }) else {
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        if let window { drag.begin(event, window: window) }
    }

    override func mouseDragged(with event: NSEvent) {
        if let window { drag.drag(event, window: window) }
    }

    override func mouseUp(with event: NSEvent) { drag.end() }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copy = NSMenuItem(title: L("复制图片"), action: #selector(copy(_:)), keyEquivalent: "c")
        copy.target = self
        menu.addItem(copy)
        menu.addItem(.separator())
        let close = NSMenuItem(title: L("关闭贴图"), action: #selector(closePinnedImage), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        return menu
    }

    /// ⌘C copies the pinned image (sent through Edit > Copy).
    @objc func copy(_ sender: Any?) { onCopy?() }

    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > 0.001 else { return }
        let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.012 : 0.12
        let delta = min(0.35, max(-0.35, event.scrollingDeltaY * sensitivity))
        onZoom?(exp(delta), event.locationInWindow)
    }

    override func magnify(with event: NSEvent) {
        onZoom?(1 + min(0.35, max(-0.35, event.magnification)), event.locationInWindow)
    }

    private func controlButton(symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.focusRingType = .none
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = .white
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        button.layer?.cornerRadius = 14
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        button.layer?.borderWidth = 1
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityLabel(label)
        return button
    }

    private func updateControlVisibility() {
        closeButton.alphaValue = isHovering ? 1 : 0
        opacityButton.alphaValue = isHovering ? 1 : 0
        closeButton.isEnabled = isHovering
        opacityButton.isEnabled = isHovering
        if !isHovering { opacityPanel.isHidden = true }
    }

    @objc private func closePinnedImage() {
        if let onClose {
            onClose()
        } else {
            window?.close()
        }
    }

    @objc private func toggleOpacityControls() {
        opacityPanel.isHidden.toggle()
    }

    @objc private func changeOpacity(_ sender: NSSlider) {
        imageAlpha = CGFloat(sender.doubleValue)
        opacityLabel.stringValue = "\(Int((imageAlpha * 100).rounded()))%"
        needsDisplay = true
        window?.invalidateShadow()
    }
}

final class CaptureEditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // SwiftUI hover states and tooltips only work when the window forwards
        // mouse-moved events; without this the toolbar showed no hover label.
        acceptsMouseMovedEvents = true
    }
}

extension AppDelegate {
    /// Launches NookBox's compact screen eyedropper, copies the sampled HEX
    /// color to the clipboard, and shows a brief confirmation toast.
    func startScreenColorPicker() {
        guard recordingSession == nil, scrollCapture == nil else {
            showStatusToast(title: L("无法启动取色器"), detail: L("请先完成或取消当前的录制/长截图"), tone: .info)
            return
        }
        if captureController?.isActive == true {
            captureController?.cancelByUser()
        }
        var excluded = Set<CGWindowID>()
        if let launcherID = quickToolWindow?.windowNumber, launcherID > 0 {
            excluded.insert(CGWindowID(launcherID))
        }
        if let toastID = colorToastPanel?.windowNumber, toastID > 0 {
            excluded.insert(CGWindowID(toastID))
        }
        screenColorPicker.start(
            excludingWindowIDs: excluded,
            onPick: { [weak self] preview in
                guard let self else { return }
                let hex = preview.hexString
                do {
                    try self.clipboard.copyText(hex, successMessage: "已取色并复制：\(hex)")
                } catch {
                    self.model.errorMessage = "复制色值失败：\(error.localizedDescription)"
                    return
                }
                self.showColorPickedToast(preview: preview)
            }
        )
    }

    private func showColorPickedToast(preview: LauncherColorPreview) {
        colorToastTask?.cancel()
        let panel: NSPanel
        if let existing = colorToastPanel {
            panel = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 68),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.level = .statusBar
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            created.ignoresMouseEvents = true
            created.isReleasedWhenClosed = false
            colorToastPanel = created
            panel = created
        }

        panel.appearance = model.appearanceMode.nsAppearance
        let hostingView = NSHostingView(rootView: ColorPickedToastView(preview: preview))
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        panel.contentView = hostingView
        panel.setContentSize(fitted)

        let targetScreen = LauncherWindowGeometry.screen(containing: NSEvent.mouseLocation, in: NSScreen.screens)
            ?? NSScreen.main
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let originX = (visible.midX - fitted.width / 2).rounded()
        let originY = (visible.maxY - fitted.height - 28).rounded()
        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        colorToastTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled, let panel else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            panel.contentView = nil
            panel.alphaValue = 1
            if self?.colorToastPanel === panel {
                self?.colorToastPanel = nil
            }
            self?.colorToastTask = nil
        }
    }

    func showCopyConfirmationToast(title: String, detail: String?) {
        showStatusToast(title: title, detail: detail, tone: .success, duration: .milliseconds(1600))
    }

    func showStatusToast(title: String,
                         detail: String?,
                         tone: StatusToastTone = .info,
                         duration: Duration = .milliseconds(2200)) {
        colorToastTask?.cancel()
        let panel: NSPanel
        if let existing = colorToastPanel {
            panel = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 60),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            created.ignoresMouseEvents = true
            created.isReleasedWhenClosed = false
            colorToastPanel = created
            panel = created
        }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        panel.appearance = model.appearanceMode.nsAppearance
        let hostingView = NSHostingView(rootView: SimpleStatusToastView(title: title, detail: detail, tone: tone))
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        panel.contentView = hostingView
        panel.setContentSize(fitted)

        let targetScreen = LauncherWindowGeometry.screen(containing: NSEvent.mouseLocation, in: NSScreen.screens)
            ?? NSScreen.main
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let originX = (visible.midX - fitted.width / 2).rounded()
        let originY = (visible.maxY - fitted.height - 28).rounded()
        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        colorToastTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let panel else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            panel.contentView = nil
            panel.alphaValue = 1
            if self?.colorToastPanel === panel {
                self?.colorToastPanel = nil
            }
            self?.colorToastTask = nil
        }
    }
}

enum StatusToastTone {
    case success
    case info
    case warning

    var symbolName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: return Palette.accent
        case .info: return Palette.accent
        case .warning: return Color(red: 0.94, green: 0.58, blue: 0.12)
        }
    }
}

private struct SimpleStatusToastView: View {
    let title: String
    let detail: String?
    var tone: StatusToastTone = .success

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: tone.symbolName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tone.color)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 300, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Palette.line, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.15), radius: 12, x: 0, y: 5)
        )
        .padding(16)
    }
}

private struct ColorPickedToastView: View {
    let preview: LauncherColorPreview

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(red: preview.redFraction, green: preview.greenFraction, blue: preview.blueFraction))
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.primary.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(preview.hexString)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.ink)
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(L("已复制到剪贴板"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Palette.accent)
                }
                Text(preview.rgbString)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Palette.line, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.15), radius: 12, x: 0, y: 5)
        )
        .padding(16)
    }
}

/// Small red dot drawn over the top-right corner of the menu bar icon.
/// It is a separate layer-backed view because the icon itself is a template
/// image, which macOS renders in one colour.
final class StatusUpdateBadgeView: NSView {
    static let side: CGFloat = 8.0
    /// Keeps the badge strictly inside a standard 22×22 `NSStatusBarButton`
    /// at the top-right corner (x: 13.0...21.0, y: 1.5...9.5) with no clipping.
    static let offsetX: CGFloat = 6.0
    static let offsetY: CGFloat = -5.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(ovalIn: bounds)
        NSColor.white.withAlphaComponent(0.95).setFill()
        ring.fill()
        NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1.0, dy: 1.0)).fill()
    }
}

@MainActor
private final class OCRToastState: ObservableObject {
    enum Kind { case loading, success, info, error }
    @Published var kind: Kind = .loading
    @Published var message = ""
}

/// Non-activating floating toast used to confirm silent OCR-to-clipboard runs
/// without opening the OCR workspace window or stealing focus.
@MainActor
private final class OCRToastController {
    private var panel: NSPanel?
    private let state = OCRToastState()
    private var hideWorkItem: DispatchWorkItem?

    func show(kind: OCRToastState.Kind, message: String, near rect: CGRect, autoHideSeconds: TimeInterval?) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        state.kind = kind
        state.message = message

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let created = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 42),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.ignoresMouseEvents = true
            created.hidesOnDeactivate = false
            created.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 4)
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.appearance = AppAppearanceMode.stored.nsAppearance
            created.contentView = NSHostingView(
                rootView: OCRToastView(state: state)
                    .environment(\.locale, AppLanguage.stored.locale)
            )
            panel = created
            targetPanel = created
        }

        if let hostView = targetPanel.contentView {
            hostView.layoutSubtreeIfNeeded()
            let fitting = hostView.fittingSize
            let size = NSSize(width: min(460, max(160, fitting.width)), height: max(40, fitting.height))
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let originX = min(max(visible.midX - size.width / 2, visible.minX + 16), visible.maxX - size.width - 16)
            let originY = min(max(visible.minY + 64, visible.minY + 16), visible.maxY - size.height - 16)
            targetPanel.setFrame(NSRect(origin: NSPoint(x: originX.rounded(), y: originY.rounded()), size: size), display: true)
        }
        targetPanel.orderFrontRegardless()

        if let autoHideSeconds {
            let item = DispatchWorkItem { [weak self] in
                self?.dismiss()
            }
            hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + autoHideSeconds, execute: item)
        }
    }

    func dismiss() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private struct OCRToastView: View {
    @ObservedObject var state: OCRToastState

    var body: some View {
        HStack(spacing: 8) {
            switch state.kind {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            case .success:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            case .info:
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            case .error:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.danger)
            }
            Text(state.message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .foregroundStyle(Palette.ink)
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
        .background { PorcelainBarBackground(cornerRadius: 20, shadowRadius: 12, shadowY: 4) }
    }
}
