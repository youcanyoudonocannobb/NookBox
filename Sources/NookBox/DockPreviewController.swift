import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SwiftUI

/// Thumbnail size presets for the iDock-inspired Dock window preview panel.
enum DockPreviewSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var dimensions: CGSize {
        switch self {
        case .small: return CGSize(width: 186, height: 116)
        case .medium: return CGSize(width: 236, height: 148)
        case .large: return CGSize(width: 296, height: 184)
        }
    }

    var titleKey: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
}

/// Which screen edge hosts the macOS Dock.
enum DockEdge: Equatable, Sendable {
    case bottom
    case left
    case right
}

/// Pure preferences and constants for Dock window preview.
struct DockPreviewState: Equatable, Sendable {
    static let hoverDelayOptions: [Double] = [0.15, 0.25, 0.4, 0.6]
    static let defaultHoverDelay: Double = 0.25
    static let hoverDelayRange: ClosedRange<Double> = 0.05...1.5

    var isEnabled: Bool
    var hoverDelay: Double
    var thumbnailSize: DockPreviewSize
    var showMinimizedWindows: Bool
    var showWindowControls: Bool

    init(
        isEnabled: Bool = false,
        hoverDelay: Double = DockPreviewState.defaultHoverDelay,
        thumbnailSize: DockPreviewSize = .medium,
        showMinimizedWindows: Bool = true,
        showWindowControls: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.hoverDelay = Self.clampedHoverDelay(hoverDelay)
        self.thumbnailSize = thumbnailSize
        self.showMinimizedWindows = showMinimizedWindows
        self.showWindowControls = showWindowControls
    }

    static func clampedHoverDelay(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return defaultHoverDelay }
        return min(max(seconds, hoverDelayRange.lowerBound), hoverDelayRange.upperBound)
    }
}

/// Pure layout, edge detection, and filtering helpers (fully unit-testable).
enum DockPreviewGeometry {
    static let cardSpacing: CGFloat = 10
    static let panelPadding: CGFloat = 12
    static let headerHeight: CGFloat = 34
    static let cardTitleHeight: CGFloat = 24
    static let panelGap: CGFloat = 10
    static let screenMargin: CGFloat = 8

    /// Detect which edge holds the visible Dock from a screen's `frame` vs `visibleFrame`.
    /// Returns `nil` when the Dock is auto-hidden or on another display.
    static func detectEdge(screenFrame: CGRect, visibleFrame: CGRect) -> DockEdge? {
        let bottomInset = visibleFrame.minY - screenFrame.minY
        let leftInset = visibleFrame.minX - screenFrame.minX
        let rightInset = screenFrame.maxX - visibleFrame.maxX

        let candidates: [(DockEdge, CGFloat)] = [
            (.bottom, bottomInset),
            (.left, leftInset),
            (.right, rightInset)
        ]
        guard let best = candidates.max(by: { $0.1 < $1.1 }), best.1 > 4 else {
            return nil
        }
        return best.0
    }

    /// Cheap pre-filter before querying the Dock over Accessibility IPC.
    /// When the Dock is visible, checks its inset strip (plus margin); when
    /// auto-hidden, checks a narrow 14 pt edge strip on bottom/left/right.
    static func isCursorNearDock(
        cursor: CGPoint,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        margin: CGFloat = 22
    ) -> Bool {
        guard screenFrame.contains(cursor) else { return false }
        if let edge = detectEdge(screenFrame: screenFrame, visibleFrame: visibleFrame) {
            switch edge {
            case .bottom:
                return cursor.y <= visibleFrame.minY + margin
            case .left:
                return cursor.x <= visibleFrame.minX + margin
            case .right:
                return cursor.x >= visibleFrame.maxX - margin
            }
        }
        // Auto-hidden Dock fallback: narrow trigger strip at bottom, left, or right.
        let trigger: CGFloat = 14
        return cursor.y <= screenFrame.minY + trigger
            || cursor.x <= screenFrame.minX + trigger
            || cursor.x >= screenFrame.maxX - trigger
    }

    /// Compute the preview panel dimensions and whether horizontal scrolling is needed.
    static func panelSize(
        windowCount: Int,
        thumbnailSize: DockPreviewSize,
        availableWidth: CGFloat,
        availableHeight: CGFloat
    ) -> (size: CGSize, usesScroll: Bool) {
        let count = max(1, windowCount)
        let cardW = thumbnailSize.dimensions.width
        let cardH = thumbnailSize.dimensions.height + cardTitleHeight
        let rawWidth = panelPadding * 2 + CGFloat(count) * cardW + CGFloat(count - 1) * cardSpacing
        let maxWidth = max(cardW + panelPadding * 2, availableWidth - screenMargin * 2)
        let clampedWidth = min(rawWidth, maxWidth)
        let usesScroll = rawWidth > maxWidth + 0.5
        let scrollBarReserve: CGFloat = usesScroll ? 8 : 0
        let rawHeight = panelPadding + headerHeight + cardH + panelPadding + scrollBarReserve
        let clampedHeight = min(rawHeight, max(180, availableHeight - screenMargin * 2))
        return (CGSize(width: ceil(clampedWidth), height: ceil(clampedHeight)), usesScroll)
    }

    /// Compute the panel origin anchored cleanly beside the hovered Dock icon.
    static func panelOrigin(
        dockItemFrame: CGRect,
        panelSize: CGSize,
        screenVisibleFrame: CGRect,
        edge: DockEdge,
        gap: CGFloat = panelGap
    ) -> CGPoint {
        let minX = screenVisibleFrame.minX + screenMargin
        let maxX = max(minX, screenVisibleFrame.maxX - panelSize.width - screenMargin)
        let minY = screenVisibleFrame.minY + screenMargin
        let maxY = max(minY, screenVisibleFrame.maxY - panelSize.height - screenMargin)

        let rawX: CGFloat
        let rawY: CGFloat
        switch edge {
        case .bottom:
            rawX = dockItemFrame.midX - panelSize.width / 2
            rawY = max(dockItemFrame.maxY + gap, screenVisibleFrame.minY + gap)
        case .left:
            rawX = max(dockItemFrame.maxX + gap, screenVisibleFrame.minX + gap)
            rawY = dockItemFrame.midY - panelSize.height / 2
        case .right:
            rawX = min(dockItemFrame.minX - panelSize.width - gap, screenVisibleFrame.maxX - panelSize.width - gap)
            rawY = dockItemFrame.midY - panelSize.height / 2
        }

        return CGPoint(
            x: min(max(rawX, minX), maxX).rounded(),
            y: min(max(rawY, minY), maxY).rounded()
        )
    }

    /// Convert an Accessibility rectangle (top-left origin on primary screen)
    /// into AppKit global screen coordinates (bottom-left origin on primary screen).
    static func axRectToCocoaRect(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: axRect.minX,
            y: primaryScreenHeight - axRect.maxY,
            width: axRect.width,
            height: axRect.height
        )
    }

    /// Aspect-fit dimensions while preserving proportions.
    static func aspectFitSize(content: CGSize, max maxSize: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0, maxSize.width > 0, maxSize.height > 0 else {
            return .zero
        }
        let scale = min(maxSize.width / content.width, maxSize.height / content.height)
        return CGSize(width: max(1, (content.width * scale).rounded()),
                      height: max(1, (content.height * scale).rounded()))
    }

    /// Filter out tiny helper surfaces, status items, and non-window layers.
    static func shouldIncludeWindow(
        bounds: CGRect,
        layer: Int,
        minWidth: CGFloat = 80,
        minHeight: CGFloat = 60
    ) -> Bool {
        layer == 0 && bounds.width >= minWidth && bounds.height >= minHeight
    }

    static func normalizePath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}

/// View model representing a single previewed window card.
struct DockPreviewWindowItem: Identifiable, Equatable {
    let id: String
    let windowID: CGWindowID?
    let title: String
    let bounds: CGRect
    let isMinimized: Bool
    let isFullScreen: Bool
    var thumbnail: NSImage?
}

@MainActor
private final class DockPreviewViewModel: ObservableObject {
    @Published var appName: String = ""
    @Published var appIcon: NSImage?
    @Published var bundleID: String = ""
    @Published var pid: pid_t = 0
    @Published var windows: [DockPreviewWindowItem] = []
    @Published var thumbnailSize: DockPreviewSize = .medium
    @Published var showWindowControls: Bool = true
    @Published var usesScroll: Bool = false
    @Published var hasScreenCapturePermission: Bool = false
    @Published var hoveredWindowID: String?
    @Published var isQuitHovered: Bool = false

    var onSelectWindow: ((String) -> Void)?
    var onCloseWindow: ((String) -> Void)?
    var onMinimizeWindow: ((String) -> Void)?
    var onToggleFullScreenWindow: ((String) -> Void)?
    var onQuitApp: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
}

private struct DockPreviewCardView: View {
    let item: DockPreviewWindowItem
    let appIcon: NSImage?
    let size: CGSize
    let showControls: Bool
    let isHovered: Bool
    let hasScreenCapturePermission: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onMinimize: () -> Void
    let onToggleFullScreen: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: size.width, height: size.height)

                if let thumbnail = item.thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size.width - 4, height: size.height - 4)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                } else {
                    VStack(spacing: 6) {
                        if let appIcon {
                            Image(nsImage: appIcon)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 40, height: 40)
                                .opacity(item.isMinimized ? 0.72 : 0.92)
                        }
                        if item.isMinimized {
                            Text(L("已最小化"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else if !hasScreenCapturePermission {
                            Text(L("需要屏幕录制权限"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                }

                if item.isMinimized && item.thumbnail != nil {
                    Text(L("已最小化"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(6)
                        .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
                }

                if showControls && isHovered {
                    HStack(spacing: 6) {
                        controlDot(color: Color(red: 1.0, green: 0.37, blue: 0.34),
                                   symbol: "xmark",
                                   help: L("关闭窗口"),
                                   action: onClose)
                        controlDot(color: Color(red: 1.0, green: 0.74, blue: 0.18),
                                   symbol: item.isMinimized ? "plus" : "minus",
                                   help: item.isMinimized ? L("恢复窗口") : L("最小化窗口"),
                                   action: onMinimize)
                        controlDot(color: Color(red: 0.15, green: 0.79, blue: 0.25),
                                   symbol: item.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                   help: item.isFullScreen ? L("退出全屏") : L("进入全屏"),
                                   action: onToggleFullScreen)
                    }
                    .padding(7)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .topLeading)))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.9) : Color.primary.opacity(0.14),
                        lineWidth: isHovered ? 1.75 : 0.75
                    )
            )
            .shadow(color: .black.opacity(isHovered ? 0.22 : 0.08), radius: isHovered ? 6 : 2, y: 2)

            HStack(spacing: 4) {
                if item.isMinimized {
                    Image(systemName: "minus.square")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(item.title)
                    .font(.system(size: 11.5, weight: isHovered ? .medium : .regular))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: size.width, alignment: .leading)
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover(perform: onHover)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(.easeOut(duration: 0.16), value: item.thumbnail != nil)
    }

    private func controlDot(
        color: Color,
        symbol: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(.black.opacity(0.16), lineWidth: 0.5))
                Image(systemName: symbol)
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.black.opacity(0.72))
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct DockPreviewPanelView: View {
    @ObservedObject var viewModel: DockPreviewViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 8) {
                if let icon = viewModel.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                }
                Text(viewModel.appName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(viewModel.windows.count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                Spacer(minLength: 10)
                Button(action: { viewModel.onQuitApp?() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "power")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(L("退出"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(viewModel.isQuitHovered ? Color.white : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(viewModel.isQuitHovered ? Color.red.opacity(0.88) : Color.primary.opacity(0.07))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { viewModel.isQuitHovered = $0 }
                .help(L("退出应用"))
            }
            .frame(height: DockPreviewGeometry.headerHeight - 6)
            .padding(.bottom, 6)

            // Cards row
            let cardSize = viewModel.thumbnailSize.dimensions
            let row = HStack(alignment: .top, spacing: DockPreviewGeometry.cardSpacing) {
                ForEach(viewModel.windows) { item in
                    DockPreviewCardView(
                        item: item,
                        appIcon: viewModel.appIcon,
                        size: cardSize,
                        showControls: viewModel.showWindowControls,
                        isHovered: viewModel.hoveredWindowID == item.id,
                        hasScreenCapturePermission: viewModel.hasScreenCapturePermission,
                        onSelect: { viewModel.onSelectWindow?(item.id) },
                        onClose: { viewModel.onCloseWindow?(item.id) },
                        onMinimize: { viewModel.onMinimizeWindow?(item.id) },
                        onToggleFullScreen: { viewModel.onToggleFullScreenWindow?(item.id) },
                        onHover: { hovering in
                            if hovering {
                                viewModel.hoveredWindowID = item.id
                            } else if viewModel.hoveredWindowID == item.id {
                                viewModel.hoveredWindowID = nil
                            }
                        }
                    )
                }
            }
            if viewModel.usesScroll {
                HorizontalWheelScrollView(showsIndicators: true) {
                    row
                }
            } else {
                row
            }
        }
        .padding(DockPreviewGeometry.panelPadding)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .onHover { viewModel.onHoverChanged?($0) }
    }
}

private final class DockPreviewFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class DockPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentView: NSView) {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
        self.contentView = contentView
    }
}

/// Off-main-thread Accessibility reader for Dock hover hit-testing and window discovery.
private enum DockAXInspector {
    struct HoveredApp: Sendable {
        let pid: pid_t
        let bundleID: String
        let appName: String
        let dockItemFrame: CGRect // AppKit global coordinates
        let edge: DockEdge
        let screenFrame: CGRect
        let visibleFrame: CGRect
    }

    struct RawWindow: @unchecked Sendable {
        let id: String
        let windowID: CGWindowID?
        let title: String
        let bounds: CGRect // CG top-left coordinates
        let isMinimized: Bool
        let isFullScreen: Bool
        let axElement: AXUIElement?
    }

    static let queue = DispatchQueue(label: "dev.nookbox.dockPreview.ax", qos: .userInteractive)

    static func hitTestDock(
        cursorAppKit: CGPoint,
        dockPID: pid_t,
        primaryScreenHeight: CGFloat,
        runningApps: [(pid: pid_t, bundleID: String, name: String, path: String?)],
        screenFrame: CGRect,
        visibleFrame: CGRect,
        ownBundleID: String?
    ) -> HoveredApp? {
        guard AXIsProcessTrusted() else { return nil }
        let cursorAX = CGPoint(x: cursorAppKit.x, y: primaryScreenHeight - cursorAppKit.y)

        let dockApp = AXUIElementCreateApplication(dockPID)
        AXUIElementSetMessagingTimeout(dockApp, 0.2)
        guard let dockChildren = copyChildren(dockApp) else { return nil }

        let byPath = Dictionary(
            runningApps.compactMap { entry in entry.path.map { ($0, entry) } },
            uniquingKeysWith: { first, _ in first }
        )
        let byName = Dictionary(
            runningApps.map { ($0.name.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for list in dockChildren {
            guard let items = copyChildren(list) else { continue }
            for item in items {
                guard let axFrame = copyFrame(item),
                      axFrame.width > 12,
                      axFrame.height > 12,
                      axFrame.insetBy(dx: -2, dy: -2).contains(cursorAX) else {
                    continue
                }
                // Ignore Trash / folders / separators / non-app Dock items.
                let subrole = copyString(item, attribute: kAXSubroleAttribute)
                if subrole != "AXApplicationDockItem" && subrole != nil {
                    continue
                }

                var matched: (pid: pid_t, bundleID: String, name: String, path: String?)?
                if let url = copyURL(item, attribute: kAXURLAttribute) {
                    let norm = DockPreviewGeometry.normalizePath(url)
                    matched = byPath[norm]
                }
                if matched == nil,
                   let title = copyString(item, attribute: kAXTitleAttribute)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() {
                    matched = byName[title]
                }
                guard let app = matched,
                      app.bundleID != "com.apple.dock",
                      app.bundleID != ownBundleID else {
                    return nil
                }

                let cocoaFrame = DockPreviewGeometry.axRectToCocoaRect(
                    axFrame,
                    primaryScreenHeight: primaryScreenHeight
                )
                let edge: DockEdge
                if let detected = DockPreviewGeometry.detectEdge(screenFrame: screenFrame, visibleFrame: visibleFrame) {
                    edge = detected
                } else if cursorAppKit.x <= screenFrame.minX + 20 {
                    edge = .left
                } else if cursorAppKit.x >= screenFrame.maxX - 20 {
                    edge = .right
                } else {
                    edge = .bottom
                }
                return HoveredApp(
                    pid: app.pid,
                    bundleID: app.bundleID,
                    appName: app.name,
                    dockItemFrame: cocoaFrame,
                    edge: edge,
                    screenFrame: screenFrame,
                    visibleFrame: visibleFrame
                )
            }
        }
        return nil
    }

    static func listWindows(
        pid: pid_t,
        appName: String,
        includeMinimized: Bool
    ) -> [RawWindow] {
        // 1. Collect CGWindow metadata for windowIDs and fallback titles/bounds.
        let cgList = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        struct CGInfo {
            let id: CGWindowID
            let bounds: CGRect
            let title: String
            let isOnScreen: Bool
        }
        var cgWindows: [CGInfo] = []
        for entry in cgList {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let rawID = entry[kCGWindowNumber as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  DockPreviewGeometry.shouldIncludeWindow(bounds: bounds, layer: layer) else {
                continue
            }
            let title = (entry[kCGWindowName as String] as? String) ?? ""
            let onScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
            cgWindows.append(CGInfo(id: CGWindowID(rawID), bounds: bounds, title: title, isOnScreen: onScreen))
        }

        // 2. Collect AX windows for accurate titles, minimized/fullscreen flags, and controls.
        var usedCGIDs = Set<CGWindowID>()
        var results: [RawWindow] = []
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        var axWinRaw: CFTypeRef?
        let axWindows: [AXUIElement]
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &axWinRaw) == .success,
           let list = axWinRaw as? [AXUIElement] {
            axWindows = list
        } else {
            axWindows = []
        }

        for (index, axWin) in axWindows.enumerated() {
            let subrole = copyString(axWin, attribute: kAXSubroleAttribute)
            if let subrole, subrole != "AXStandardWindow" && subrole != "AXDialog" && subrole != "AXFloatingWindow" {
                continue
            }
            let isMinimized = copyBool(axWin, attribute: kAXMinimizedAttribute) ?? false
            if isMinimized && !includeMinimized { continue }
            let isFullScreen = copyBool(axWin, attribute: "AXFullScreen") ?? false
            let frame = copyFrame(axWin) ?? .zero
            if !isMinimized && !DockPreviewGeometry.shouldIncludeWindow(bounds: frame, layer: 0) {
                continue
            }
            let rawTitle = copyString(axWin, attribute: kAXTitleAttribute)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            // Match to the closest unused CGWindowID by frame & title.
            var matchedCG: CGInfo?
            var bestScore = CGFloat.greatestFiniteMagnitude
            for cg in cgWindows where !usedCGIDs.contains(cg.id) {
                if !frame.isEmpty {
                    let delta = abs(cg.bounds.minX - frame.minX)
                        + abs(cg.bounds.minY - frame.minY)
                        + abs(cg.bounds.width - frame.width)
                        + abs(cg.bounds.height - frame.height)
                    if delta < 24 && delta < bestScore {
                        bestScore = delta
                        matchedCG = cg
                    }
                } else if !rawTitle.isEmpty && cg.title == rawTitle {
                    matchedCG = cg
                    break
                }
            }
            if let matchedCG { usedCGIDs.insert(matchedCG.id) }

            let displayTitle = !rawTitle.isEmpty ? rawTitle : (matchedCG?.title.isEmpty == false ? matchedCG!.title : appName)
            let id = matchedCG.map { "cg-\($0.id)" } ?? "ax-\(pid)-\(index)-\(displayTitle)"
            results.append(RawWindow(
                id: id,
                windowID: matchedCG?.id,
                title: displayTitle,
                bounds: frame.isEmpty ? (matchedCG?.bounds ?? .zero) : frame,
                isMinimized: isMinimized,
                isFullScreen: isFullScreen,
                axElement: axWin
            ))
        }

        // 3. Fallback: if AX returned nothing (e.g. sandboxed/unresponsive), surface on-screen CG windows.
        if results.isEmpty {
            for cg in cgWindows where cg.isOnScreen {
                results.append(RawWindow(
                    id: "cg-\(cg.id)",
                    windowID: cg.id,
                    title: cg.title.isEmpty ? appName : cg.title,
                    bounds: cg.bounds,
                    isMinimized: false,
                    isFullScreen: false,
                    axElement: nil
                ))
            }
        }

        // Show visible windows before minimized windows.
        return results.sorted {
            if $0.isMinimized != $1.isMinimized { return !$0.isMinimized }
            return false
        }
    }

    static func raiseWindow(_ window: RawWindow, pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateAllWindows])
        }
        guard let axWin = window.axElement else { return }
        AXUIElementSetMessagingTimeout(axWin, 0.25)
        if window.isMinimized {
            AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    static func closeWindow(_ window: RawWindow) {
        guard let axWin = window.axElement else { return }
        pressButton(on: axWin, attribute: kAXCloseButtonAttribute)
    }

    static func toggleMinimize(_ window: RawWindow) {
        guard let axWin = window.axElement else { return }
        AXUIElementSetMessagingTimeout(axWin, 0.25)
        let target: CFBoolean = window.isMinimized ? kCFBooleanFalse : kCFBooleanTrue
        if AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, target) != .success {
            pressButton(on: axWin, attribute: kAXMinimizeButtonAttribute)
        }
    }

    static func toggleFullScreen(_ window: RawWindow) {
        guard let axWin = window.axElement else { return }
        pressButton(on: axWin, attribute: "AXFullScreenButton")
    }

    private static func pressButton(on element: AXUIElement, attribute: String) {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let raw,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return
        }
        let button = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(button, 0.25)
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }

    private static func copyChildren(_ element: AXUIElement) -> [AXUIElement]? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
              let children = raw as? [AXUIElement] else {
            return nil
        }
        return children
    }

    private static func copyString(_ element: AXUIElement, attribute: String) -> String? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let text = raw as? String else {
            return nil
        }
        return text
    }

    private static func copyBool(_ element: AXUIElement, attribute: String) -> Bool? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else {
            return nil
        }
        if let flag = raw as? Bool { return flag }
        if let num = raw as? NSNumber { return num.boolValue }
        return nil
    }

    private static func copyURL(_ element: AXUIElement, attribute: String) -> URL? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else {
            return nil
        }
        if let url = raw as? URL { return url }
        if let nsURL = raw as? NSURL { return nsURL as URL }
        return nil
    }

    private static func copyFrame(_ element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let posVal = copyAXValue(element, attribute: kAXPositionAttribute),
              let sizeVal = copyAXValue(element, attribute: kAXSizeAttribute),
              AXValueGetValue(posVal, .cgPoint, &origin),
              AXValueGetValue(sizeVal, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func copyAXValue(_ element: AXUIElement, attribute: String) -> AXValue? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let raw,
              CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        return (raw as! AXValue)
    }
}

/// Manages the iDock-inspired Dock window preview floating panel.
@MainActor
final class DockPreviewController: NSObject {
    private(set) var state = DockPreviewState()
    private let viewModel = DockPreviewViewModel()
    private var panel: DockPreviewPanel?

    var isPreviewVisible: Bool {
        panel?.isVisible == true
    }

    private var pollTimer: Timer?
    private var showWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?
    private var captureTask: Task<Void, Never>?

    private var isInspecting = false
    private var pendingAppPID: pid_t?
    private var displayedApp: DockAXInspector.HoveredApp?
    private var rawWindowsByID: [String: DockAXInspector.RawWindow] = [:]
    private var generation = 0
    private var idleTeardownWorkItem: DispatchWorkItem?

    func setup(initialState: DockPreviewState) {
        state = initialState
        viewModel.thumbnailSize = initialState.thumbnailSize
        viewModel.showWindowControls = initialState.showWindowControls
        viewModel.onSelectWindow = { [weak self] id in self?.selectWindow(id: id) }
        viewModel.onCloseWindow = { [weak self] id in self?.closeWindow(id: id) }
        viewModel.onMinimizeWindow = { [weak self] id in self?.toggleMinimize(id: id) }
        viewModel.onToggleFullScreenWindow = { [weak self] id in self?.toggleFullScreen(id: id) }
        viewModel.onQuitApp = { [weak self] in self?.quitDisplayedApp() }
        // Hover state is computed directly from NSEvent.mouseLocation on every
        // timer tick so a dropped SwiftUI .onHover exit event can never pin the panel open.
        viewModel.onHoverChanged = nil
        updatePolling()
    }

    func updatePreferences(_ next: DockPreviewState) {
        state = next
        viewModel.thumbnailSize = next.thumbnailSize
        viewModel.showWindowControls = next.showWindowControls
        if !next.isEnabled {
            dismiss(releasePanelImmediately: true)
        }
        updatePolling()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        dismiss(releasePanelImmediately: true)
    }

    private func updatePolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard state.isEnabled else { return }
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        timer.tolerance = 0.015
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func isCursorInsidePanel(_ cursor: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.insetBy(dx: -2, dy: -2).contains(cursor)
    }

    private func isCursorInBridge(cursor: CGPoint, app: DockAXInspector.HoveredApp) -> Bool {
        guard let panel, panel.isVisible else { return false }
        let item = app.dockItemFrame
        let pf = panel.frame
        switch app.edge {
        case .bottom:
            return cursor.x >= item.minX - 6 && cursor.x <= item.maxX + 6
                && cursor.y >= item.minY - 2 && cursor.y <= pf.minY + 4
        case .left:
            return cursor.y >= item.minY - 6 && cursor.y <= item.maxY + 6
                && cursor.x >= item.minX - 2 && cursor.x <= pf.minX + 4
        case .right:
            return cursor.y >= item.minY - 6 && cursor.y <= item.maxY + 6
                && cursor.x >= pf.maxX - 4 && cursor.x <= item.maxX + 2
        }
    }

    private func tick() {
        guard state.isEnabled else { return }
        let cursor = NSEvent.mouseLocation
        let onPanel = isCursorInsidePanel(cursor)

        // Clicking outside the preview panel dismisses it immediately.
        if NSEvent.pressedMouseButtons != 0 {
            if !onPanel && panel?.isVisible == true {
                dismiss()
            }
            return
        }

        if onPanel {
            cancelPendingHide()
            cancelPendingShow()
            pendingAppPID = nil
            return
        }

        if let app = displayedApp, isCursorInBridge(cursor: cursor, app: app) {
            cancelPendingHide()
        }

        guard !isInspecting else { return }

        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) else {
            pendingAppPID = nil
            cancelPendingShow()
            scheduleHide(after: 0.1)
            return
        }

        guard DockPreviewGeometry.isCursorNearDock(
            cursor: cursor,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        ) else {
            pendingAppPID = nil
            cancelPendingShow()
            if panel?.isVisible == true {
                let inBridge = displayedApp.map { isCursorInBridge(cursor: cursor, app: $0) } ?? false
                if !inBridge {
                    scheduleHide(after: 0.1)
                }
            }
            return
        }

        guard let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first?.processIdentifier else {
            return
        }

        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screen.frame.height
        let ownBundleID = Bundle.main.bundleIdentifier
        let runningApps = NSWorkspace.shared.runningApplications.compactMap { app -> (pid: pid_t, bundleID: String, name: String, path: String?)? in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier else { return nil }
            let path = app.bundleURL.map { DockPreviewGeometry.normalizePath($0) }
            return (app.processIdentifier, bundleID, app.localizedName ?? bundleID, path)
        }
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame

        isInspecting = true
        DockAXInspector.queue.async { [weak self] in
            let hovered = DockAXInspector.hitTestDock(
                cursorAppKit: cursor,
                dockPID: dockPID,
                primaryScreenHeight: primaryHeight,
                runningApps: runningApps,
                screenFrame: screenFrame,
                visibleFrame: visibleFrame,
                ownBundleID: ownBundleID
            )
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isInspecting = false
                    self.handleHoveredDockApp(hovered)
                }
            }
        }
    }

    private func handleHoveredDockApp(_ hovered: DockAXInspector.HoveredApp?) {
        guard state.isEnabled else { return }
        guard let hovered else {
            pendingAppPID = nil
            cancelPendingShow()
            if panel?.isVisible == true {
                let cursor = NSEvent.mouseLocation
                let onPanel = isCursorInsidePanel(cursor)
                let inBridge = displayedApp.map { isCursorInBridge(cursor: cursor, app: $0) } ?? false
                if !onPanel && !inBridge {
                    scheduleHide(after: 0.1)
                }
            }
            return
        }

        cancelPendingHide()
        if displayedApp?.pid == hovered.pid && panel?.isVisible == true {
            return
        }
        if pendingAppPID == hovered.pid {
            return
        }

        pendingAppPID = hovered.pid
        cancelPendingShow()

        // Zero delay when gliding directly from one Dock icon to an adjacent one.
        let delay = (panel?.isVisible == true) ? 0.03 : state.hoverDelay
        let work = DispatchWorkItem { [weak self] in
            self?.presentPreview(for: hovered)
        }
        showWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func presentPreview(for hovered: DockAXInspector.HoveredApp) {
        guard state.isEnabled else { return }
        generation += 1
        let requestGen = generation
        let includeMinimized = state.showMinimizedWindows
        let pid = hovered.pid
        let appName = hovered.appName

        DockAXInspector.queue.async { [weak self] in
            let rawWindows = DockAXInspector.listWindows(
                pid: pid,
                appName: appName,
                includeMinimized: includeMinimized
            )
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, requestGen == self.generation, self.state.isEnabled else { return }
                    // Re-check live cursor so a fast exit never pops up a stale preview.
                    let cursor = NSEvent.mouseLocation
                    let stillOnIcon = hovered.dockItemFrame.insetBy(dx: -10, dy: -10).contains(cursor)
                    let onPanel = self.isCursorInsidePanel(cursor)
                    guard stillOnIcon || onPanel else {
                        self.pendingAppPID = nil
                        return
                    }
                    guard !rawWindows.isEmpty else {
                        self.dismiss()
                        return
                    }
                    self.displayPanel(for: hovered, rawWindows: rawWindows, generation: requestGen)
                }
            }
        }
    }

    private func displayPanel(
        for hovered: DockAXInspector.HoveredApp,
        rawWindows: [DockAXInspector.RawWindow],
        generation requestGen: Int
    ) {
        displayedApp = hovered
        rawWindowsByID = Dictionary(rawWindows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let canCapture = CGPreflightScreenCaptureAccess()
        viewModel.appName = hovered.appName
        viewModel.appIcon = NSRunningApplication(processIdentifier: hovered.pid)?.icon
        viewModel.bundleID = hovered.bundleID
        viewModel.pid = hovered.pid
        viewModel.thumbnailSize = state.thumbnailSize
        viewModel.showWindowControls = state.showWindowControls
        viewModel.hasScreenCapturePermission = canCapture
        viewModel.hoveredWindowID = nil
        viewModel.windows = rawWindows.map {
            DockPreviewWindowItem(
                id: $0.id,
                windowID: $0.windowID,
                title: $0.title,
                bounds: $0.bounds,
                isMinimized: $0.isMinimized,
                isFullScreen: $0.isFullScreen,
                thumbnail: nil
            )
        }

        layoutAndShowPanel(for: hovered)

        captureTask?.cancel()
        guard canCapture else { return }

        let targetIDs = Dictionary(
            rawWindows.compactMap { win in win.windowID.map { ($0, win.id) } },
            uniquingKeysWith: { first, _ in first }
        )
        let maxSize = state.thumbnailSize.dimensions
        let scale = NSScreen.screens.first(where: { $0.frame == hovered.screenFrame })?.backingScaleFactor ?? 2.0

        captureTask = Task { @MainActor [weak self] in
            guard let self, !targetIDs.isEmpty else { return }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            ) else { return }
            guard requestGen == self.generation, !Task.isCancelled else { return }

            let matching = content.windows.filter { targetIDs[$0.windowID] != nil }
            for scWindow in matching {
                guard requestGen == self.generation, !Task.isCancelled else { return }
                let fit = DockPreviewGeometry.aspectFitSize(
                    content: scWindow.frame.size,
                    max: CGSize(width: maxSize.width * scale, height: maxSize.height * scale)
                )
                guard fit.width > 0, fit.height > 0 else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let config = SCStreamConfiguration()
                config.width = Int(fit.width)
                config.height = Int(fit.height)
                config.showsCursor = false
                config.capturesShadowsOnly = false
                if let cgImage = try? await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                ) {
                    guard requestGen == self.generation, !Task.isCancelled else { return }
                    let image = NSImage(
                        cgImage: cgImage,
                        size: NSSize(width: fit.width / scale, height: fit.height / scale)
                    )
                    if let itemID = targetIDs[scWindow.windowID],
                       let idx = self.viewModel.windows.firstIndex(where: { $0.id == itemID }) {
                        self.viewModel.windows[idx].thumbnail = image
                    }
                }
            }
        }
    }

    private func layoutAndShowPanel(for hovered: DockAXInspector.HoveredApp) {
        let sizing = DockPreviewGeometry.panelSize(
            windowCount: viewModel.windows.count,
            thumbnailSize: state.thumbnailSize,
            availableWidth: hovered.visibleFrame.width,
            availableHeight: hovered.visibleFrame.height
        )
        viewModel.usesScroll = sizing.usesScroll

        idleTeardownWorkItem?.cancel()
        idleTeardownWorkItem = nil
        if panel == nil {
            let hosting = DockPreviewFirstMouseHostingView(rootView: DockPreviewPanelView(viewModel: viewModel))
            panel = DockPreviewPanel(contentView: hosting)
        }
        guard let panel else { return }
        let origin = DockPreviewGeometry.panelOrigin(
            dockItemFrame: hovered.dockItemFrame,
            panelSize: sizing.size,
            screenVisibleFrame: hovered.visibleFrame,
            edge: hovered.edge
        )
        panel.setFrame(NSRect(origin: origin, size: sizing.size), display: true)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                panel.animator().alphaValue = 1
            }
        }
    }

    private func selectWindow(id: String) {
        guard let app = displayedApp, let raw = rawWindowsByID[id] else {
            dismiss()
            return
        }
        dismiss()
        DockAXInspector.queue.async {
            DockAXInspector.raiseWindow(raw, pid: app.pid)
        }
    }

    private func closeWindow(id: String) {
        guard let raw = rawWindowsByID.removeValue(forKey: id) else { return }
        viewModel.windows.removeAll { $0.id == id }
        DockAXInspector.queue.async {
            DockAXInspector.closeWindow(raw)
        }
        if viewModel.windows.isEmpty {
            dismiss()
        } else if let app = displayedApp {
            layoutAndShowPanel(for: app)
        }
    }

    private func toggleMinimize(id: String) {
        guard let raw = rawWindowsByID[id] else { return }
        DockAXInspector.queue.async {
            DockAXInspector.toggleMinimize(raw)
        }
        if let app = displayedApp {
            let gen = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                guard let self, gen == self.generation else { return }
                self.presentPreview(for: app)
            }
        }
    }

    private func toggleFullScreen(id: String) {
        guard let raw = rawWindowsByID[id] else { return }
        dismiss()
        DockAXInspector.queue.async {
            DockAXInspector.toggleFullScreen(raw)
        }
    }

    private func quitDisplayedApp() {
        guard let app = displayedApp else { return }
        dismiss()
        NSRunningApplication(processIdentifier: app.pid)?.terminate()
    }

    private func cancelPendingShow() {
        generation += 1
        showWorkItem?.cancel()
        showWorkItem = nil
    }

    private func cancelPendingHide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
    }

    private func scheduleHide(after delay: TimeInterval) {
        guard panel?.isVisible == true else { return }
        // Do NOT cancel an already-scheduled hide countdown, otherwise the
        // polling tick would keep resetting the timer and the panel would never hide.
        guard hideWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hideWorkItem = nil
            let cursor = NSEvent.mouseLocation
            if self.isCursorInsidePanel(cursor) {
                return
            }
            if let app = self.displayedApp,
               app.dockItemFrame.insetBy(dx: -4, dy: -4).contains(cursor) || self.isCursorInBridge(cursor: cursor, app: app) {
                return
            }
            self.dismiss()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func dismiss(releasePanelImmediately: Bool = false) {
        generation += 1
        cancelPendingShow()
        cancelPendingHide()
        idleTeardownWorkItem?.cancel()
        idleTeardownWorkItem = nil
        captureTask?.cancel()
        captureTask = nil
        pendingAppPID = nil
        displayedApp = nil
        rawWindowsByID.removeAll()
        viewModel.windows.removeAll()
        viewModel.appName = ""
        viewModel.appIcon = nil
        viewModel.hoveredWindowID = nil
        viewModel.isQuitHovered = false
        panel?.orderOut(nil)
        if releasePanelImmediately {
            panel?.contentView = nil
            panel = nil
        } else if panel != nil {
            let teardown = DispatchWorkItem { [weak self] in
                guard let self, self.panel?.isVisible != true else { return }
                self.panel?.contentView = nil
                self.panel = nil
                self.idleTeardownWorkItem = nil
            }
            idleTeardownWorkItem = teardown
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: teardown)
        }
    }
}
