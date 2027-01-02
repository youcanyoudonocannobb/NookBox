import AppKit
import Foundation
import SwiftUI

/// Smart desktop file categories inspired by DeskX.
enum DesktopFileCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case folders
    case images
    case documents
    case media
    case archives
    case code
    case apps
    case other

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .folders: return "文件夹"
        case .images: return "图片"
        case .documents: return "文档"
        case .media: return "影音"
        case .archives: return "压缩包"
        case .code: return "代码与配置"
        case .apps: return "应用"
        case .other: return "其他"
        }
    }

    var symbol: String {
        switch self {
        case .folders: return "folder.fill"
        case .images: return "photo.fill"
        case .documents: return "doc.text.fill"
        case .media: return "film.fill"
        case .archives: return "archivebox.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .apps: return "app.fill"
        case .other: return "doc.fill"
        }
    }

    var tint: Color {
        switch self {
        case .folders: return Color(red: 0.25, green: 0.56, blue: 0.96)
        case .images: return Color(red: 0.95, green: 0.45, blue: 0.30)
        case .documents: return Color(red: 0.16, green: 0.67, blue: 0.48)
        case .media: return Color(red: 0.65, green: 0.36, blue: 0.92)
        case .archives: return Color(red: 0.88, green: 0.60, blue: 0.16)
        case .code: return Color(red: 0.14, green: 0.60, blue: 0.72)
        case .apps: return Color(red: 0.35, green: 0.45, blue: 0.90)
        case .other: return Color.secondary
        }
    }

    static func classify(fileName: String, isDirectory: Bool) -> DesktopFileCategory {
        let lowerName = fileName.lowercased()
        if lowerName.hasSuffix(".app") {
            return .apps
        }
        if isDirectory {
            return .folders
        }
        let ext = (lowerName as NSString).pathExtension
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "svg", "bmp", "tiff", "tif", "ico", "psd", "ai", "raw", "cr2", "nef":
            return .images
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "csv", "pages", "numbers", "key", "epub", "odt":
            return .documents
        case "mp4", "mov", "mkv", "avi", "flv", "wmv", "webm", "mp3", "wav", "m4a", "flac", "aac", "ogg":
            return .media
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "iso", "xip":
            return .archives
        case "swift", "py", "js", "ts", "tsx", "jsx", "java", "kt", "go", "rs", "c", "cpp", "h", "hpp", "m", "mm", "rb", "php", "sh", "zsh", "sql", "json", "xml", "yaml", "yml", "toml", "ini", "plist", "html", "css", "scss", "vue":
            return .code
        default:
            return .other
        }
    }
}

/// Persisted external folder mapped onto the Desktop Organizer board.
struct DesktopMappedFolder: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var path: String

    init(id: UUID = UUID(), name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

/// Record of a single file move made by "一键整理桌面", enabling exact Undo.
struct DesktopOrganizeMoveRecord: Codable, Equatable, Sendable {
    let sourcePath: String
    let destinationPath: String
}

/// Pure file-classification, filtering, and archive-planning helpers.
enum DesktopOrganizerLogic {
    static let archiveRootFolderName = "桌面整理"
    private static let ignoredExtensions: Set<String> = ["download", "crdownload", "part", "tmp"]

    static func shouldIncludeItem(name: String) -> Bool {
        guard !name.isEmpty,
              !name.hasPrefix("."),
              name != archiveRootFolderName else {
            return false
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return !ignoredExtensions.contains(ext)
    }

    /// Generate a collision-free destination URL inside `directory` by appending ` (2)`, ` (3)`, etc.
    static func uniqueDestinationURL(
        for fileName: String,
        in directory: URL,
        existingNames: Set<String>
    ) -> URL {
        if !existingNames.contains(fileName) {
            return directory.appendingPathComponent(fileName)
        }
        let ns = fileName as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? fileName : ns.deletingPathExtension
        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if !existingNames.contains(candidate) {
                return directory.appendingPathComponent(candidate)
            }
            index += 1
        }
    }

    /// Group desktop entries into ordered category buckets (skipping empty groups).
    static func groupEntries(
        _ items: [DesktopOrganizerFileItem]
    ) -> [(category: DesktopFileCategory, items: [DesktopOrganizerFileItem])] {
        let grouped = Dictionary(grouping: items, by: \.category)
        return DesktopFileCategory.allCases.compactMap { category in
            guard let bucket = grouped[category], !bucket.isEmpty else { return nil }
            let sorted = bucket.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            return (category, sorted)
        }
    }

    static func filterEntries(
        _ items: [DesktopOrganizerFileItem],
        query: String
    ) -> [DesktopOrganizerFileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            $0.name.lowercased().contains(trimmed)
                || L($0.category.titleKey).lowercased().contains(trimmed)
        }
    }

    /// Computes the Desktop Organizer panel frame beside the floating orb:
    /// if the orb is on the left half of its display, place the panel to the
    /// orb's right; if on the right half, place it to the orb's left.
    static func boardFrame(
        relativeTo orbFrame: NSRect,
        panelSize: NSSize,
        within visibleFrame: NSRect,
        gap: CGFloat = 10,
        edgePadding: CGFloat = 8
    ) -> NSRect {
        let maxWidth = max(320, visibleFrame.width - edgePadding * 2)
        let maxHeight = max(320, visibleFrame.height - edgePadding * 2)
        let width = min(max(320, panelSize.width), maxWidth)
        let height = min(max(320, panelSize.height), maxHeight)

        let minX = visibleFrame.minX + edgePadding
        let maxX = max(minX, visibleFrame.maxX - edgePadding - width)
        let minY = visibleFrame.minY + edgePadding
        let maxY = max(minY, visibleFrame.maxY - edgePadding - height)

        let orbOnLeft = orbFrame.midX < visibleFrame.midX
        let desiredX = orbOnLeft
            ? orbFrame.maxX + gap
            : orbFrame.minX - gap - width
        let desiredY = orbFrame.midY - height / 2

        return NSRect(
            x: min(max(desiredX, minX), maxX),
            y: min(max(desiredY, minY), maxY),
            width: width,
            height: height
        )
    }
}

struct DesktopOrganizerFileItem: Identifiable, Equatable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let category: DesktopFileCategory
    let modifiedAt: Date?
    let fileSize: Int64?

    var id: String { url.path }
}

struct DesktopOrganizerState: Equatable, Sendable {
    var isEnabled: Bool = false
    var showFloatingOrb: Bool = true
    var orbOpacity: Double = 0.85

    static func clampedOrbOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return 0.85 }
        return min(max(value, 0.35), 1.0)
    }
}

@MainActor
private final class DesktopOrganizerViewModel: ObservableObject {
    @Published var desktopItems: [DesktopOrganizerFileItem] = []
    @Published var mappedFolders: [DesktopMappedFolder] = []
    @Published var mappedItemsByID: [UUID: [DesktopOrganizerFileItem]] = [:]
    @Published var selectedWorkspaceID: String = "desktop" // "desktop" or folder UUID string
    @Published var searchQuery: String = ""
    @Published var statusMessage: String?
    @Published var canUndoLastOrganize: Bool = false
    @Published var desktopIconsHidden: Bool = false
    @Published var collapsedCategories: Set<DesktopFileCategory> = []
    @Published var orbOpacity: Double = 0.85

    var onRefresh: (() -> Void)?
    var onOrganizeNow: (() -> Void)?
    var onUndoLastOrganize: (() -> Void)?
    var onToggleDesktopIcons: (() -> Void)?
    var onAddMappedFolder: (() -> Void)?
    var onRemoveMappedFolder: ((UUID) -> Void)?
    var onToggleBoard: (() -> Void)?
    var onCloseBoard: (() -> Void)?
}

private struct DesktopOrganizerBoardView: View {
    @ObservedObject var viewModel: DesktopOrganizerViewModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.4)
            workspaceStrip
            Divider().opacity(0.35)
            searchBar
            Divider().opacity(0.3)
            ScrollView {
                if viewModel.selectedWorkspaceID == "desktop" {
                    desktopGroupsView
                } else if let uuid = UUID(uuidString: viewModel.selectedWorkspaceID),
                          let folder = viewModel.mappedFolders.first(where: { $0.id == uuid }) {
                    mappedFolderView(folder)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let message = viewModel.statusMessage {
                Divider().opacity(0.3)
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.grid.2x2.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .allowsHitTesting(false)
            Text(L("桌面整理"))
                .font(.system(size: 13, weight: .semibold))
                .allowsHitTesting(false)
            Spacer()
                .allowsHitTesting(false)
            Button(action: { viewModel.onToggleDesktopIcons?() }) {
                Label(
                    L(viewModel.desktopIconsHidden ? "显示桌面图标" : "隐藏桌面图标"),
                    systemImage: viewModel.desktopIconsHidden ? "eye" : "eye.slash"
                )
                .labelStyle(.iconOnly)
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help(L(viewModel.desktopIconsHidden ? "显示桌面图标" : "隐藏桌面图标"))

            if viewModel.canUndoLastOrganize {
                Button(action: { viewModel.onUndoLastOrganize?() }) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help(L("撤销上次整理"))
            }

            Button(action: { viewModel.onOrganizeNow?() }) {
                Text(L("一键整理"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L("按分类整理桌面文件到「桌面整理」文件夹（可撤销）"))

            Button(action: { viewModel.onCloseBoard?() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var workspaceStrip: some View {
        HorizontalWheelScrollView(showsIndicators: false) {
            HStack(spacing: 6) {
                workspacePill(id: "desktop", title: L("桌面"), symbol: "desktopcomputer", removable: nil)
                ForEach(viewModel.mappedFolders) { folder in
                    workspacePill(
                        id: folder.id.uuidString,
                        title: folder.name,
                        symbol: "folder",
                        removable: { viewModel.onRemoveMappedFolder?(folder.id) }
                    )
                }
                Button(action: { viewModel.onAddMappedFolder?() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(L("映射文件夹"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private func workspacePill(
        id: String,
        title: String,
        symbol: String,
        removable: (() -> Void)?
    ) -> some View {
        let active = viewModel.selectedWorkspaceID == id
        return HStack(spacing: 4) {
            Button {
                viewModel.selectedWorkspaceID = id
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 10.5, weight: .medium))
                    Text(title)
                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let removable, active {
                Button(action: removable) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .opacity(0.75)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(active ? Color.white : Color.primary.opacity(0.85))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(active ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(L("筛选桌面文件或分类…"), text: $viewModel.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button(action: { viewModel.onRefresh?() }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("刷新"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { searchFocused = true }
    }

    @ViewBuilder
    private var desktopGroupsView: some View {
        let filtered = DesktopOrganizerLogic.filterEntries(viewModel.desktopItems, query: viewModel.searchQuery)
        let groups = DesktopOrganizerLogic.groupEntries(filtered)
        if groups.isEmpty {
            emptyState(viewModel.desktopItems.isEmpty ? L("桌面很整洁，暂时没有散落文件") : L("没有匹配的文件"))
        } else {
            LazyVStack(spacing: 10) {
                ForEach(groups, id: \.category) { group in
                    categoryCard(category: group.category, items: group.items)
                }
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func mappedFolderView(_ folder: DesktopMappedFolder) -> some View {
        let items = viewModel.mappedItemsByID[folder.id] ?? []
        let filtered = DesktopOrganizerLogic.filterEntries(items, query: viewModel.searchQuery)
        if filtered.isEmpty {
            emptyState(items.isEmpty ? L("该文件夹为空") : L("没有匹配的文件"))
        } else {
            LazyVStack(spacing: 2) {
                ForEach(filtered) { item in
                    fileRow(item)
                }
            }
            .padding(10)
        }
    }

    private func categoryCard(category: DesktopFileCategory, items: [DesktopOrganizerFileItem]) -> some View {
        let collapsed = viewModel.collapsedCategories.contains(category)
        return VStack(spacing: 0) {
            Button {
                if collapsed {
                    viewModel.collapsedCategories.remove(category)
                } else {
                    viewModel.collapsedCategories.insert(category)
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: category.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(category.tint)
                    Text(L(category.titleKey))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(items.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                    Spacer()
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !collapsed {
                Divider().opacity(0.3)
                VStack(spacing: 1) {
                    ForEach(items) { item in
                        fileRow(item)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func fileRow(_ item: DesktopOrganizerFileItem) -> some View {
        let icon = NSWorkspace.shared.icon(forFile: item.url.path)
        return HStack(spacing: 8) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 20, height: 20)
            Text(item.name)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("在访达中显示"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            NSWorkspace.shared.open(item.url)
        }
        .contextMenu {
            Button(L("打开")) { NSWorkspace.shared.open(item.url) }
            Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button(L("移到废纸篓"), role: .destructive) {
                try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                viewModel.onRefresh?()
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

/// Pure AppKit floating orb view: no SwiftUI `Button` or `NSHostingView`
/// sits between mouse events and window dragging, so dragging works at 100%
/// reliability on every macOS version.
private final class DesktopOrbNativeView: NSVisualEffectView {
    var onClick: (() -> Void)?
    var onDragChanged: ((NSRect) -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?

    private let iconView = NSImageView()
    private var startMouse: NSPoint = .zero
    private var startOrigin: NSPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = min(frameRect.width, frameRect.height) / 2
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor

        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        let img = NSImage(systemSymbolName: "rectangle.grid.2x2.fill", accessibilityDescription: L("桌面整理"))?
            .withSymbolConfiguration(config)
        iconView.image = img
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22)
        ])
        toolTip = L("显示/隐藏桌面整理")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        startMouse = NSEvent.mouseLocation
        startOrigin = window.frame.origin
        var didDrag = false

        // Synchronous event tracking loop guarantees drag events are never
        // dropped by .nonactivatingPanel or SwiftUI layers.
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let current = NSEvent.mouseLocation
            let dx = current.x - startMouse.x
            let dy = current.y - startMouse.y
            if next.type == .leftMouseDragged {
                if !didDrag && hypot(dx, dy) > 3 {
                    didDrag = true
                }
                if didDrag {
                    var target = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    if let screen = NSScreen.screens.first(where: { $0.frame.contains(current) }) ?? window.screen ?? NSScreen.main {
                        let visible = screen.visibleFrame
                        target.x = min(max(target.x, visible.minX), max(visible.minX, visible.maxX - window.frame.width))
                        target.y = min(max(target.y, visible.minY), max(visible.minY, visible.maxY - window.frame.height))
                    }
                    window.setFrameOrigin(target)
                    onDragChanged?(window.frame)
                }
            } else if next.type == .leftMouseUp {
                if didDrag {
                    onDragEnded?(window.frame.origin)
                } else {
                    onClick?()
                }
                break
            }
        }
    }
}

private final class DesktopOrganizerFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class DesktopOrganizerPanel: NSPanel {
    /// When set, any left-click in the top draggable header strip outside
    /// interactive right-hand buttons smoothly drags the panel directly.
    var headerDragHeight: CGFloat = 0
    /// Trailing width reserved for the right-side header buttons.
    var headerTrailingButtonsWidth: CGFloat = 190
    var onFrameChanged: ((NSRect) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect, contentView: NSView, level: NSWindow.Level, resizable: Bool) {
        super.init(
            contentRect: contentRect,
            styleMask: resizable ? [.borderless, .resizable, .nonactivatingPanel] : [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = true
        isMovableByWindowBackground = false
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        self.contentView = contentView
    }

    override func sendEvent(_ event: NSEvent) {
        if headerDragHeight > 0, event.type == .leftMouseDown {
            let local = event.locationInWindow
            let inHeaderY = local.y >= frame.height - headerDragHeight && local.y <= frame.height
            let inDragX = local.x >= 0 && local.x < frame.width - headerTrailingButtonsWidth
            if inHeaderY && inDragX {
                let startMouse = NSEvent.mouseLocation
                let startOrigin = frame.origin
                var didDrag = false
                while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                    let current = NSEvent.mouseLocation
                    let dx = current.x - startMouse.x
                    let dy = current.y - startMouse.y
                    if next.type == .leftMouseDragged {
                        if !didDrag && hypot(dx, dy) > 2 {
                            didDrag = true
                        }
                        if didDrag {
                            setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                        }
                    } else if next.type == .leftMouseUp {
                        if didDrag {
                            onFrameChanged?(frame)
                        }
                        break
                    }
                }
                return
            }
        }
        super.sendEvent(event)
    }
}

/// DeskX-inspired Desktop Organizer: non-destructive category board, mapped
/// folder workspaces, one-click reversible archiving, floating orb, and
/// Finder desktop-icon visibility toggle.
@MainActor
final class DesktopOrganizerController: NSObject {
    private static let mappedFoldersKey = "desktopOrganizer.mappedFolders.v1"
    private static let lastMovesKey = "desktopOrganizer.lastMoves.v1"
    private static let boardFrameKey = "desktopOrganizer.boardFrame.v1"
    private static let orbOriginKey = "desktopOrganizer.orbOrigin.v1"
    private static let boardWindowLevel = NSWindow.Level.floating
    private static let orbWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

    private(set) var state = DesktopOrganizerState()
    private let viewModel = DesktopOrganizerViewModel()
    private var boardPanel: DesktopOrganizerPanel?
    private var orbPanel: DesktopOrganizerPanel?
    private var boardFrameObserver: [NSObjectProtocol] = []
    private var desktopWatcher: DispatchSourceFileSystemObject?
    private var watcherDebounce: DispatchWorkItem?
    private var lastMoves: [DesktopOrganizeMoveRecord] = []

    var onDesktopIconsToggled: ((Bool) -> Void)?

    var isBoardVisible: Bool {
        boardPanel?.isVisible == true
    }

    func setup(initialState: DesktopOrganizerState) {
        state = initialState
        viewModel.orbOpacity = initialState.orbOpacity
        viewModel.mappedFolders = Self.loadMappedFolders()
        lastMoves = Self.loadLastMoves()
        viewModel.canUndoLastOrganize = !lastMoves.isEmpty
        viewModel.desktopIconsHidden = Self.areDesktopIconsHidden()

        viewModel.onRefresh = { [weak self] in self?.refreshAll() }
        viewModel.onOrganizeNow = { [weak self] in self?.organizeDesktopNow() }
        viewModel.onUndoLastOrganize = { [weak self] in self?.undoLastOrganize() }
        viewModel.onToggleDesktopIcons = { [weak self] in self?.toggleDesktopIconsVisibility() }
        viewModel.onAddMappedFolder = { [weak self] in self?.promptAddMappedFolder() }
        viewModel.onRemoveMappedFolder = { [weak self] id in self?.removeMappedFolder(id: id) }
        viewModel.onToggleBoard = { [weak self] in self?.toggleBoard() }
        viewModel.onCloseBoard = { [weak self] in self?.hideBoard() }

        applyState()
    }

    func updatePreferences(_ next: DesktopOrganizerState) {
        state = next
        viewModel.orbOpacity = next.orbOpacity
        orbPanel?.alphaValue = CGFloat(next.orbOpacity)
        applyState()
    }

    func stop() {
        watcherDebounce?.cancel()
        watcherDebounce = nil
        desktopWatcher?.cancel()
        desktopWatcher = nil
        for observer in boardFrameObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        boardFrameObserver.removeAll()
        boardPanel?.orderOut(nil)
        orbPanel?.orderOut(nil)
    }

    func toggleBoard() {
        if boardPanel?.isVisible == true {
            hideBoard()
        } else {
            showBoard()
        }
    }

    func showBoard() {
        ensureBoardPanel()
        if state.showFloatingOrb {
            ensureOrbPanel()
            orbPanel?.orderFrontRegardless()
            positionBoardRelativeToOrb(saveFrame: true)
        }
        refreshAll()
        boardPanel?.makeKeyAndOrderFront(nil)
    }

    func hideBoard() {
        teardownBoardPanel()
    }

    private func teardownBoardPanel() {
        for observer in boardFrameObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        boardFrameObserver.removeAll()
        boardPanel?.orderOut(nil)
        boardPanel?.contentView = nil
        boardPanel = nil
    }

    func refreshAll() {
        let desktopURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        viewModel.desktopItems = Self.scanFolder(desktopURL, filterDesktopArchive: true)
        var mapped: [UUID: [DesktopOrganizerFileItem]] = [:]
        for folder in viewModel.mappedFolders {
            mapped[folder.id] = Self.scanFolder(folder.url, filterDesktopArchive: false)
        }
        viewModel.mappedItemsByID = mapped
        viewModel.desktopIconsHidden = Self.areDesktopIconsHidden()
    }

    /// Safely moves loose Desktop items into `~/Desktop/桌面整理/<分类>` with
    /// collision-free renaming and saves the move log for one-click undo.
    @discardableResult
    func organizeDesktopNow() -> Int {
        let fm = FileManager.default
        let desktopURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        let archiveRoot = desktopURL.appendingPathComponent(DesktopOrganizerLogic.archiveRootFolderName, isDirectory: true)
        let items = Self.scanFolder(desktopURL, filterDesktopArchive: true)
        guard !items.isEmpty else {
            viewModel.statusMessage = L("桌面很整洁，暂时没有需要整理的文件")
            return 0
        }

        var moves: [DesktopOrganizeMoveRecord] = []
        for item in items {
            let categoryDir = archiveRoot.appendingPathComponent(L(item.category.titleKey), isDirectory: true)
            do {
                try fm.createDirectory(at: categoryDir, withIntermediateDirectories: true)
                let existing = Set((try? fm.contentsOfDirectory(atPath: categoryDir.path)) ?? [])
                let dest = DesktopOrganizerLogic.uniqueDestinationURL(
                    for: item.name,
                    in: categoryDir,
                    existingNames: existing
                )
                try fm.moveItem(at: item.url, to: dest)
                moves.append(DesktopOrganizeMoveRecord(sourcePath: item.url.path, destinationPath: dest.path))
            } catch {
                continue
            }
        }

        if !moves.isEmpty {
            lastMoves = moves
            Self.saveLastMoves(moves)
            viewModel.canUndoLastOrganize = true
            viewModel.statusMessage = String(format: L("已整理 %d 项到「桌面整理」文件夹（可撤销）"), moves.count)
        }
        refreshAll()
        return moves.count
    }

    /// Restores every item moved during the most recent `organizeDesktopNow()` call.
    @discardableResult
    func undoLastOrganize() -> Int {
        guard !lastMoves.isEmpty else { return 0 }
        let fm = FileManager.default
        var restored = 0
        for record in lastMoves.reversed() {
            let src = URL(fileURLWithPath: record.destinationPath)
            let orig = URL(fileURLWithPath: record.sourcePath)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: orig.path) else { continue }
            do {
                try fm.moveItem(at: src, to: orig)
                restored += 1
            } catch {
                continue
            }
        }
        lastMoves = []
        Self.saveLastMoves([])
        viewModel.canUndoLastOrganize = false
        viewModel.statusMessage = String(format: L("已还原 %d 项到桌面"), restored)
        refreshAll()
        return restored
    }

    func toggleDesktopIconsVisibility() {
        let currentlyHidden = Self.areDesktopIconsHidden()
        let showIcons = currentlyHidden // flip: hidden -> show (true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", showIcons ? "true" : "false"]
        try? process.run()
        process.waitUntilExit()

        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        restart.arguments = ["Finder"]
        try? restart.run()

        viewModel.desktopIconsHidden = !showIcons
        viewModel.statusMessage = L(showIcons ? "已显示桌面图标" : "已隐藏桌面图标")
        onDesktopIconsToggled?(!showIcons)
    }

    func promptAddMappedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("映射")
        // Stay above the floating organizer board and orb.
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            addMappedFolder(url: url)
        }
    }

    func addMappedFolder(url: URL) {
        let path = url.standardizedFileURL.path
        if viewModel.mappedFolders.contains(where: { $0.path == path }) { return }
        let folder = DesktopMappedFolder(name: url.lastPathComponent, path: path)
        viewModel.mappedFolders.append(folder)
        Self.saveMappedFolders(viewModel.mappedFolders)
        viewModel.selectedWorkspaceID = folder.id.uuidString
        refreshAll()
    }

    func removeMappedFolder(id: UUID) {
        viewModel.mappedFolders.removeAll { $0.id == id }
        viewModel.mappedItemsByID.removeValue(forKey: id)
        if viewModel.selectedWorkspaceID == id.uuidString {
            viewModel.selectedWorkspaceID = "desktop"
        }
        Self.saveMappedFolders(viewModel.mappedFolders)
    }

    var mappedFolders: [DesktopMappedFolder] { viewModel.mappedFolders }
    var canUndoLastOrganize: Bool { !lastMoves.isEmpty }
    var areIconsHidden: Bool { viewModel.desktopIconsHidden }

    static func areDesktopIconsHidden() -> Bool {
        let cfDefaults = UserDefaults(suiteName: "com.apple.finder")
        if let value = cfDefaults?.object(forKey: "CreateDesktop") as? Bool {
            return !value
        }
        return false
    }

    private func applyState() {
        if state.isEnabled {
            startWatchingDesktop()
            if state.showFloatingOrb {
                ensureOrbPanel()
                orbPanel?.orderFrontRegardless()
                if boardPanel?.isVisible == true {
                    positionBoardRelativeToOrb(saveFrame: true)
                }
            } else {
                orbPanel?.orderOut(nil)
            }
        } else {
            desktopWatcher?.cancel()
            desktopWatcher = nil
            orbPanel?.orderOut(nil)
            orbPanel?.contentView = nil
            orbPanel = nil
            teardownBoardPanel()
        }
    }

    private func orbScreen(for orbFrame: NSRect) -> NSScreen? {
        let center = NSPoint(x: orbFrame.midX, y: orbFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? orbPanel?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func positionBoardRelativeToOrb(saveFrame: Bool) {
        guard state.showFloatingOrb, let orbPanel, let boardPanel else { return }
        let visible = orbScreen(for: orbPanel.frame)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let target = DesktopOrganizerLogic.boardFrame(
            relativeTo: orbPanel.frame,
            panelSize: boardPanel.frame.size,
            within: visible
        )
        if boardPanel.frame != target {
            boardPanel.setFrame(target, display: true)
        }
        if saveFrame {
            Self.saveBoardFrame(target)
        }
    }

    private func ensureBoardPanel() {
        if boardPanel != nil { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let defaultRect = NSRect(
            x: visible.maxX - 390 - 24,
            y: visible.maxY - min(560, visible.height - 80) - 24,
            width: 390,
            height: min(560, visible.height - 80)
        )
        let savedRect = Self.loadBoardFrame(within: NSScreen.screens.map(\.visibleFrame)) ?? defaultRect
        let rect: NSRect
        if state.showFloatingOrb, let orbPanel {
            let orbVisible = orbScreen(for: orbPanel.frame)?.visibleFrame ?? visible
            rect = DesktopOrganizerLogic.boardFrame(
                relativeTo: orbPanel.frame,
                panelSize: savedRect.size,
                within: orbVisible
            )
        } else {
            rect = savedRect
        }
        let hosting = DesktopOrganizerFirstMouseHostingView(rootView: DesktopOrganizerBoardView(viewModel: viewModel))
        let panel = DesktopOrganizerPanel(
            contentRect: rect,
            contentView: hosting,
            level: Self.boardWindowLevel,
            resizable: true
        )
        panel.minSize = NSSize(width: 320, height: 320)
        panel.headerDragHeight = 44
        panel.headerTrailingButtonsWidth = 175
        panel.onFrameChanged = { frame in
            Self.saveBoardFrame(frame)
        }
        boardPanel = panel

        let nc = NotificationCenter.default
        let resizeObs = nc.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let frame = panel?.frame else { return }
                Self.saveBoardFrame(frame)
            }
        }
        boardFrameObserver.append(resizeObs)
    }

    private func ensureOrbPanel() {
        if orbPanel != nil { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let defaultOrigin = NSPoint(x: visible.maxX - 58, y: visible.midY - 20)
        let origin = Self.loadOrbOrigin(within: NSScreen.screens.map(\.visibleFrame)) ?? defaultOrigin
        let rect = NSRect(origin: origin, size: NSSize(width: 44, height: 44))
        let orbView = DesktopOrbNativeView(frame: NSRect(origin: .zero, size: rect.size))
        orbView.onClick = { [weak self] in
            self?.toggleBoard()
        }
        orbView.onDragChanged = { [weak self] _ in
            guard let self, self.boardPanel?.isVisible == true else { return }
            self.positionBoardRelativeToOrb(saveFrame: false)
        }
        orbView.onDragEnded = { [weak self] newOrigin in
            Self.saveOrbOrigin(newOrigin)
            guard let self, self.boardPanel?.isVisible == true else { return }
            self.positionBoardRelativeToOrb(saveFrame: true)
        }
        let panel = DesktopOrganizerPanel(
            contentRect: rect,
            contentView: orbView,
            level: Self.orbWindowLevel,
            resizable: false
        )
        panel.alphaValue = CGFloat(state.orbOpacity)
        orbPanel = panel
    }

    private static func saveBoardFrame(_ frame: NSRect) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: boardFrameKey)
    }

    private static func loadBoardFrame(within visibleFrames: [NSRect]) -> NSRect? {
        guard let raw = UserDefaults.standard.string(forKey: boardFrameKey) else { return nil }
        let rect = NSRectFromString(raw)
        guard rect.width >= 320, rect.height >= 320,
              visibleFrames.contains(where: { $0.intersects(rect) }) else {
            return nil
        }
        return rect
    }

    private static func saveOrbOrigin(_ origin: NSPoint) {
        UserDefaults.standard.set(NSStringFromPoint(origin), forKey: orbOriginKey)
    }

    private static func loadOrbOrigin(within visibleFrames: [NSRect]) -> NSPoint? {
        guard let raw = UserDefaults.standard.string(forKey: orbOriginKey) else { return nil }
        let origin = NSPointFromString(raw)
        let rect = NSRect(origin: origin, size: NSSize(width: 44, height: 44))
        guard visibleFrames.contains(where: { $0.intersects(rect) }) else {
            return nil
        }
        return origin
    }

    private func startWatchingDesktop() {
        guard desktopWatcher == nil else { return }
        let desktopPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
        let fd = open(desktopPath, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleRefresh()
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        desktopWatcher = source
    }

    private func scheduleRefresh() {
        watcherDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshAll()
        }
        watcherDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private static func scanFolder(_ folder: URL, filterDesktopArchive: Bool) -> [DesktopOrganizerFileItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls.compactMap { url -> DesktopOrganizerFileItem? in
            let name = url.lastPathComponent
            if filterDesktopArchive && !DesktopOrganizerLogic.shouldIncludeItem(name: name) {
                return nil
            }
            if name.hasPrefix(".") { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = values?.isDirectory ?? false
            let category = DesktopFileCategory.classify(fileName: name, isDirectory: isDir)
            return DesktopOrganizerFileItem(
                url: url,
                name: name,
                isDirectory: isDir,
                category: category,
                modifiedAt: values?.contentModificationDate,
                fileSize: values?.fileSize.map(Int64.init)
            )
        }
    }

    private static func loadMappedFolders() -> [DesktopMappedFolder] {
        guard let data = UserDefaults.standard.data(forKey: mappedFoldersKey),
              let decoded = try? JSONDecoder().decode([DesktopMappedFolder].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func saveMappedFolders(_ folders: [DesktopMappedFolder]) {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        UserDefaults.standard.set(data, forKey: mappedFoldersKey)
    }

    private static func loadLastMoves() -> [DesktopOrganizeMoveRecord] {
        guard let data = UserDefaults.standard.data(forKey: lastMovesKey),
              let decoded = try? JSONDecoder().decode([DesktopOrganizeMoveRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func saveLastMoves(_ moves: [DesktopOrganizeMoveRecord]) {
        guard let data = try? JSONEncoder().encode(moves) else { return }
        UserDefaults.standard.set(data, forKey: lastMovesKey)
    }
}
