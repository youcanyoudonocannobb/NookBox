import AppKit
import FinderSync
import os

@objc(PawShotFinderSync)
final class PawShotFinderSync: FIFinderSync {
    private let controller = FIFinderSyncController.default()
    private let logger = Logger(subsystem: "dev.shiguang.screenshot.finder", category: "menu")
    private let signposter = OSSignposter(subsystem: "dev.shiguang.screenshot.finder", category: "menu")
    private var scope: FinderScope?
    private var depth: FinderMenuDepth = .two
    private var favorites: [FinderMenuFavorite] = []
    private var apps: [FinderMenuApp] = []
    private var appIcons: [UUID: NSImage] = [:]
    private var menuTags: [UUID: Int] = [:]
    private var nextMenuTag = 1
    private var titles: [String: String] = [:]
    private var icons: [String: NSImage] = [:]

    override init() {
        super.init()
        reloadSettings()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(settingsDidChange(_:)),
            name: FinderMenuSettings.didChange, object: nil
        )
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(volumesDidChange(_:)), name: NSWorkspace.didMountNotification, object: nil)
        workspace.addObserver(self, selector: #selector(volumesDidChange(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        reloadSettings()
    }

    @objc private func volumesDidChange(_ notification: Notification) {
        if scope?.coversAllFolders == true { updateDirectoryURLs() }
    }

    private func reloadSettings() {
        let settings = FinderMenuSettings.load()
        scope = settings?.scope
        depth = settings?.depth ?? .two
        favorites = settings?.favorites ?? []
        apps = settings?.apps ?? []
        appIcons = Dictionary(apps.compactMap { app in
            app.icon.flatMap(NSImage.init(data:)).map { icon -> (UUID, NSImage) in
                icon.size = NSSize(width: 16, height: 16)
                return (app.id, icon)
            }
        }, uniquingKeysWith: { first, _ in first })
        let menuIDs = Set(favorites.map(\.id) + apps.map(\.id))
        menuTags = menuTags.filter { menuIDs.contains($0.key) }
        let keys = ["新建文件", "自定义后缀名…", "新建自定义后缀文件…", "显示隐藏文件", "隐藏隐藏文件",
                    "复制路径", "复制文件名", "在终端中打开", "复制到", "复制到…", "移动到", "移动到…",
                    "选择文件夹…", "常用目录", "打开「%@」", "压缩为", "解压到此处", "用应用打开", "用「%@」打开", "彻底删除"] +
            FinderFileFormat.allCases.flatMap { [$0.menuTitle, $0.windowTitle] } +
            FinderArchiveFormat.allCases.flatMap { [$0.menuTitle, $0.flatTitle] }
        let bundle = Bundle(for: PawShotFinderSync.self)
        titles = Dictionary(uniqueKeysWithValues: keys.map {
            ($0, AppLocalization.text($0, language: settings?.language ?? .simplifiedChinese, bundle: bundle))
        })
        updateDirectoryURLs()
    }

    private func updateDirectoryURLs() {
        var directories = Set(scope.map { [$0.directory] } ?? [])
        if scope?.coversAllFolders == true {
            // Finder watches each mounted volume separately from the startup disk.
            let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes)
            directories.formUnion(volumes ?? [])
        }
        if controller.directoryURLs != directories { controller.directoryURLs = directories }
    }

    private var containingApp: URL {
        Bundle(for: PawShotFinderSync.self).bundleURL
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let interval = signposter.beginInterval("BuildFinderMenu")
        defer { signposter.endInterval("BuildFinderMenu", interval) }
        guard let scope else { return nil }
        let actions = NSMenu()
        switch menuKind {
        case .contextualMenuForContainer:
            guard let folder = controller.targetedURL(), scope.relativePath(to: folder) != nil else { return nil }
            addNewFiles(to: actions)
            addApps(to: actions, action: #selector(openFolderWithApp(_:)))
            add("复制路径", icon: "link", #selector(copyFolderPath(_:)), to: actions)
            add("在终端中打开", icon: "terminal", #selector(openFolderTerminal(_:)), to: actions)
            addToggleHiddenFiles(to: actions)
        case .contextualMenuForItems:
            let selected = selection()
            guard let request = scope.request(.copyPaths, for: selected) else { return nil }
            addApps(to: actions, action: #selector(openSelectionWithApp(_:)))
            let volumeRoots = Set((controller.directoryURLs ?? []).map { $0.standardizedFileURL.path })
            let canTransfer = !request.paths.contains(.root) &&
                !selected.contains { volumeRoots.contains($0.standardizedFileURL.path) }
            if request.paths.allSatisfy({ $0.name.flatMap(FinderArchiveOperation.suffix(for:)) != nil }) {
                add("解压到此处", icon: "tray.and.arrow.up", #selector(extract(_:)), to: actions)
            }
            if canTransfer, request.paths.allSatisfy({ $0.parent == request.paths.first?.parent }) {
                addCompress(to: actions)
            }
            add("复制路径", icon: "link", #selector(copySelectedPaths(_:)), to: actions)
            add("复制文件名", icon: "textformat", #selector(copySelectedNames(_:)), to: actions)
            if selected.count == 1 {
                add("在终端中打开", icon: "terminal", #selector(openSelectedTerminal(_:)), to: actions)
            }
            if canTransfer {
                addTransfer(.copy, to: actions)
                addTransfer(.move, to: actions)
                actions.addItem(.separator())
                add("彻底删除", icon: "trash.fill", #selector(permanentDelete(_:)), to: actions)
            }
        default:
            return nil
        }
        addFavorites(to: actions)
        return actions
    }

    private static let fileFormatTagBase = 10_000

    private func addNewFiles(to menu: NSMenu) {
        let formats = actionGroup("新建文件", icon: "doc.badge.plus", in: menu)
        var lastGroup: Int?
        for (index, format) in FinderFileFormat.allCases.enumerated() {
            if depth == .two, let prev = lastGroup, prev != format.group {
                formats.addItem(.separator())
            }
            lastGroup = format.group
            let title = label(depth == .one ? format.windowTitle : format.menuTitle)
            let item = formats.addItem(withTitle: title, action: #selector(createNewFile(_:)), keyEquivalent: "")
            item.tag = Self.fileFormatTagBase + index
            setImage(format.iconKey, on: item)
        }
        if depth == .two {
            formats.addItem(.separator())
        }
        add(depth == .one ? "新建自定义后缀文件…" : "自定义后缀名…",
            icon: "doc.badge.gearshape",
            #selector(createCustomFile(_:)),
            to: formats)
    }

    private func addToggleHiddenFiles(to menu: NSMenu) {
        let showing = isShowingHiddenFiles()
        add(showing ? "隐藏隐藏文件" : "显示隐藏文件",
            icon: showing ? "eye.slash" : "eye",
            #selector(toggleHiddenFiles(_:)),
            to: menu)
    }

    private func isShowingHiddenFiles() -> Bool {
        guard let value = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "AppleShowAllFiles") else {
            return false
        }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let text = value as? String {
            return ["true", "yes", "1"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return false
    }

    private func addCompress(to menu: NSMenu) {
        let formats = actionGroup("压缩为", icon: "archivebox", in: menu)
        let entries: [(FinderArchiveFormat, String, Selector)] = [
            (.zip, "doc.zipper", #selector(compressZip(_:))),
            (.tarGz, "shippingbox", #selector(compressTarGz(_:))),
            (.sevenZ, "square.stack.3d.up", #selector(compress7z(_:))),
            (.tarXz, "cube.box", #selector(compressTarXz(_:))),
            (.tarBz2, "archive.bz2", #selector(compressTarBz2(_:))),
            (.tar, "tray.full", #selector(compressTar(_:))),
        ]
        for (format, icon, action) in entries {
            add(depth == .one ? format.flatTitle : format.menuTitle, icon: icon, action, to: formats)
        }
    }

    private func addTransfer(_ operation: FinderTransfer, to menu: NSMenu) {
        let titleKey = operation == .copy ? "复制到" : "移动到"
        let flatKey = operation == .copy ? "复制到…" : "移动到…"
        let icon = operation == .copy ? "doc.on.doc" : "arrow.right.to.line"
        let pickerAction = operation == .copy ? #selector(copyInto(_:)) : #selector(moveInto(_:))
        let favoriteAction = operation == .copy ? #selector(copyToFavorite(_:)) : #selector(moveToFavorite(_:))
        guard depth == .two else {
            add(flatKey, icon: icon, pickerAction, to: menu)
            return
        }
        let destinations = actionGroup(titleKey, icon: icon, in: menu)
        for favorite in favorites {
            let item = destinations.addItem(withTitle: favorite.title, action: favoriteAction, keyEquivalent: "")
            item.tag = tag(for: favorite.id)
            setImage(favorite.symbol, on: item)
        }
        if !favorites.isEmpty {
            destinations.addItem(.separator())
        }
        add("选择文件夹…", icon: "folder", pickerAction, to: destinations)
    }

    private func addFavorites(to menu: NSMenu) {
        guard !favorites.isEmpty else { return }
        let list = actionGroup("常用目录", icon: "star", in: menu)
        for favorite in favorites {
            let title = depth == .one ? String(format: label("打开「%@」"), favorite.title) : favorite.title
            let item = list.addItem(withTitle: title, action: #selector(openFavorite(_:)), keyEquivalent: "")
            item.tag = tag(for: favorite.id)
            setImage(favorite.symbol, on: item)
        }
    }

    private func addApps(to menu: NSMenu, action: Selector) {
        guard !apps.isEmpty else { return }
        let list = actionGroup("用应用打开", icon: "arrow.up.forward.app", in: menu)
        for app in apps {
            let title = depth == .one ? String(format: label("用「%@」打开"), app.title) : app.title
            let item = list.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.tag = tag(for: app.id)
            if let icon = appIcons[app.id] { show(icon, on: item) } else { setImage("app.dashed", on: item) }
        }
    }

    /// Finder copies menu items across processes and keeps only their integer tag.
    private func tag(for id: UUID) -> Int {
        if let tag = menuTags[id] { return tag }
        let tag = nextMenuTag
        nextMenuTag += 1
        menuTags[id] = tag
        return tag
    }

    private func menuID(for sender: Any?) -> UUID? {
        guard let item = sender as? NSMenuItem else { return nil }
        return menuTags.first { $0.value == item.tag }?.key
    }

    private func actionGroup(_ key: String, icon: String, in menu: NSMenu) -> NSMenu {
        guard depth == .two else { return menu }
        let group = menu.addItem(withTitle: label(key), action: nil, keyEquivalent: "")
        setImage(icon, on: group)
        let contents = NSMenu(title: group.title)
        group.submenu = contents
        return contents
    }

    private func label(_ key: String) -> String { titles[key] ?? key }

    private func add(_ key: String, icon: String, _ action: Selector, to menu: NSMenu) {
        let item = menu.addItem(withTitle: label(key), action: action, keyEquivalent: "")
        setImage(icon, on: item)
    }

    private func setImage(_ symbol: String, on item: NSMenuItem) {
        if icons[symbol] == nil { icons[symbol] = makeIcon(symbol) }
        show(icons[symbol], on: item)
    }

    private func show(_ image: NSImage?, on item: NSMenuItem) {
        item.image = image
        // The public property was added in macOS 27. Use its setter so older SDKs can build the extension.
        if item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
            item.setValue(1, forKey: "preferredImageVisibility") // NSMenuItem.ImageVisibility.visible
        }
    }

    private struct BadgeStyle {
        let symbol: String
        let top: NSColor
        let bottom: NSColor

        init(_ symbol: String, top: (CGFloat, CGFloat, CGFloat), bottom: (CGFloat, CGFloat, CGFloat)) {
            self.symbol = symbol
            self.top = NSColor(srgbRed: top.0, green: top.1, blue: top.2, alpha: 1)
            self.bottom = NSColor(srgbRed: bottom.0, green: bottom.1, blue: bottom.2, alpha: 1)
        }
    }

    private func badgeStyle(for key: String) -> BadgeStyle {
        switch key {
        case "doc.badge.plus":
            return BadgeStyle("doc.fill.badge.plus", top: (0.37, 0.44, 0.96), bottom: (0.25, 0.31, 0.85))
        case "doc.badge.gearshape":
            return BadgeStyle("doc.badge.gearshape", top: (0.93, 0.45, 0.16), bottom: (0.80, 0.31, 0.08))
        case "eye":
            return BadgeStyle("eye.fill", top: (0.14, 0.68, 0.84), bottom: (0.06, 0.52, 0.70))
        case "eye.slash":
            return BadgeStyle("eye.slash.fill", top: (0.48, 0.53, 0.62), bottom: (0.35, 0.40, 0.49))
        case "doc.text":
            return BadgeStyle("doc.text.fill", top: (0.24, 0.62, 0.99), bottom: (0.08, 0.46, 0.92))
        case "doc.richtext":
            return BadgeStyle("doc.richtext.fill", top: (0.65, 0.40, 0.99), bottom: (0.49, 0.24, 0.88))
        case "text.document":
            return BadgeStyle("doc.plaintext.fill", top: (0.46, 0.44, 0.96), bottom: (0.33, 0.31, 0.86))
        case "file.docx":
            return BadgeStyle("doc.text.fill", top: (0.16, 0.49, 0.96), bottom: (0.08, 0.34, 0.82))
        case "file.xlsx":
            return BadgeStyle("tablecells", top: (0.16, 0.74, 0.43), bottom: (0.08, 0.58, 0.30))
        case "file.pptx":
            return BadgeStyle("rectangle.on.rectangle.angled", top: (0.97, 0.43, 0.22), bottom: (0.84, 0.27, 0.11))
        case "curlybraces":
            return BadgeStyle("curlybraces", top: (1.00, 0.64, 0.16), bottom: (0.91, 0.47, 0.04))
        case "file.yaml":
            return BadgeStyle("list.bullet.indent", top: (0.76, 0.38, 0.96), bottom: (0.60, 0.23, 0.84))
        case "file.xml":
            return BadgeStyle("chevron.left.forwardslash.chevron.right", top: (0.12, 0.72, 0.82), bottom: (0.05, 0.55, 0.67))
        case "tablecells":
            return BadgeStyle("tablecells", top: (0.20, 0.80, 0.46), bottom: (0.10, 0.65, 0.34))
        case "file.sql":
            return BadgeStyle("cylinder.fill", top: (0.37, 0.44, 0.96), bottom: (0.24, 0.30, 0.85))
        case "file.html":
            return BadgeStyle("globe", top: (0.98, 0.45, 0.20), bottom: (0.86, 0.29, 0.09))
        case "file.css":
            return BadgeStyle("paintbrush.fill", top: (0.18, 0.64, 0.98), bottom: (0.07, 0.47, 0.89))
        case "file.js":
            return BadgeStyle("bolt.fill", top: (0.98, 0.74, 0.12), bottom: (0.88, 0.56, 0.02))
        case "file.ts":
            return BadgeStyle("chevron.left.forwardslash.chevron.right", top: (0.17, 0.52, 0.96), bottom: (0.09, 0.38, 0.84))
        case "file.py":
            return BadgeStyle("chevron.left.forwardslash.chevron.right", top: (0.16, 0.68, 0.76), bottom: (0.08, 0.51, 0.64))
        case "file.sh":
            return BadgeStyle("terminal", top: (0.28, 0.32, 0.38), bottom: (0.16, 0.19, 0.24))
        case "trash.fill":
            return BadgeStyle("trash.fill", top: (0.98, 0.29, 0.28), bottom: (0.83, 0.14, 0.17))
        case "archivebox":
            return BadgeStyle("archivebox.fill", top: (1.00, 0.61, 0.15), bottom: (0.90, 0.44, 0.03))
        case "doc.zipper":
            return BadgeStyle("doc.zipper", top: (1.00, 0.63, 0.16), bottom: (0.90, 0.46, 0.04))
        case "shippingbox":
            return BadgeStyle("shippingbox.fill", top: (0.16, 0.75, 0.80), bottom: (0.07, 0.59, 0.67))
        case "square.stack.3d.up":
            return BadgeStyle("square.stack.3d.up.fill", top: (0.41, 0.44, 0.96), bottom: (0.28, 0.31, 0.86))
        case "cube.box":
            return BadgeStyle("cube.box.fill", top: (0.64, 0.39, 0.99), bottom: (0.49, 0.24, 0.88))
        case "archive.bz2":
            return BadgeStyle("shippingbox.fill", top: (0.99, 0.45, 0.33), bottom: (0.87, 0.29, 0.19))
        case "tray.full":
            return BadgeStyle("tray.full.fill", top: (0.50, 0.55, 0.63), bottom: (0.37, 0.42, 0.50))
        case "tray.and.arrow.up":
            return BadgeStyle("tray.and.arrow.up.fill", top: (0.20, 0.80, 0.46), bottom: (0.10, 0.65, 0.34))
        case "link":
            return BadgeStyle("link", top: (0.15, 0.73, 0.82), bottom: (0.06, 0.57, 0.68))
        case "textformat":
            return BadgeStyle("textformat", top: (0.67, 0.40, 0.99), bottom: (0.52, 0.24, 0.89))
        case "terminal":
            return BadgeStyle("terminal", top: (0.27, 0.30, 0.36), bottom: (0.15, 0.17, 0.22))
        case "doc.on.doc":
            return BadgeStyle("doc.on.doc.fill", top: (0.22, 0.60, 0.99), bottom: (0.07, 0.44, 0.91))
        case "arrow.right.to.line":
            return BadgeStyle("arrow.right.to.line", top: (0.52, 0.42, 0.99), bottom: (0.38, 0.27, 0.89))
        case "star":
            return BadgeStyle("star.fill", top: (1.00, 0.72, 0.14), bottom: (0.93, 0.55, 0.03))
        case "desktopcomputer":
            return BadgeStyle("desktopcomputer", top: (0.37, 0.45, 0.95), bottom: (0.25, 0.33, 0.84))
        case "folder":
            return BadgeStyle("folder.fill", top: (0.25, 0.64, 0.99), bottom: (0.11, 0.49, 0.91))
        case "arrow.down.circle":
            return BadgeStyle("arrow.down", top: (0.21, 0.80, 0.46), bottom: (0.10, 0.65, 0.34))
        case "arrow.up.forward.app":
            return BadgeStyle("arrow.up.forward", top: (0.99, 0.34, 0.50), bottom: (0.87, 0.19, 0.36))
        case "app.dashed":
            return BadgeStyle("app.dashed", top: (0.56, 0.60, 0.68), bottom: (0.42, 0.46, 0.54))
        default:
            return BadgeStyle(key, top: (0.25, 0.64, 0.99), bottom: (0.11, 0.49, 0.91))
        }
    }

    private func makeIcon(_ symbol: String) -> NSImage? {
        let style = badgeStyle(for: symbol)
        let size = NSSize(width: 16, height: 16)
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        guard let glyph = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config),
              let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // Set the point size before creating the context so CoreGraphics uses 2x backing scale.
        pixels.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: pixels) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        let tileRect = NSRect(x: 0.5, y: 0.5, width: 15, height: 15)
        let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: 3.8, yRadius: 3.8)
        NSGradient(starting: style.top, ending: style.bottom)?.draw(in: tilePath, angle: -90)

        // Subtle luminous inner rim keeps every tile crisp over Finder's accent selection highlight.
        NSColor.white.withAlphaComponent(0.38).setStroke()
        let innerRim = NSBezierPath(roundedRect: tileRect.insetBy(dx: 0.35, dy: 0.35), xRadius: 3.45, yRadius: 3.45)
        innerRim.lineWidth = 0.7
        innerRim.stroke()

        // Hairline outer edge keeps lighter badges sharp on light menus.
        NSColor.black.withAlphaComponent(0.08).setStroke()
        tilePath.lineWidth = 0.5
        tilePath.stroke()

        let maxSide: CGFloat = 9.4
        let scale = min(maxSide / max(glyph.size.width, 1), maxSide / max(glyph.size.height, 1))
        let width = glyph.size.width * scale
        let height = glyph.size.height * scale
        let glyphRect = NSRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
        glyph.draw(in: glyphRect)

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let png = pixels.representation(using: .png, properties: [:]),
              let image = NSImage(data: png) else { return nil }
        image.size = size
        return image
    }

    private func selection() -> [URL] {
        if let selected = controller.selectedItemURLs(), !selected.isEmpty { return selected }
        return targetedFolder()
    }

    private func targetedFolder() -> [URL] { controller.targetedURL().map { [$0] } ?? [] }

    @objc func createNewFile(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        let index = item.tag - Self.fileFormatTagBase
        let all = FinderFileFormat.allCases
        guard all.indices.contains(index) else { return }
        send(.create(all[index]), for: targetedFolder())
    }
    @objc func createCustomFile(_ sender: Any?) { send(.createCustom, for: targetedFolder()) }
    @objc func toggleHiddenFiles(_ sender: Any?) { send(.toggleHiddenFiles, for: targetedFolder()) }
    @objc func permanentDelete(_ sender: Any?) { send(.permanentDelete, for: selection()) }
    @objc func copyFolderPath(_ sender: Any?) { send(.copyPaths, for: targetedFolder()) }
    @objc func copySelectedPaths(_ sender: Any?) { send(.copyPaths, for: selection()) }
    @objc func copySelectedNames(_ sender: Any?) { send(.copyNames, for: selection()) }
    @objc func openFolderTerminal(_ sender: Any?) { send(.openTerminal, for: targetedFolder()) }
    @objc func openSelectedTerminal(_ sender: Any?) { send(.openTerminal, for: selection()) }
    @objc func copyInto(_ sender: Any?) { send(.transfer(.copy), for: selection()) }
    @objc func moveInto(_ sender: Any?) { send(.transfer(.move), for: selection()) }
    @objc func copyToFavorite(_ sender: Any?) { transferToFavorite(.copy, sender: sender) }
    @objc func moveToFavorite(_ sender: Any?) { transferToFavorite(.move, sender: sender) }
    @objc func compressZip(_ sender: Any?) { send(.archive(.compress(.zip)), for: selection()) }
    @objc func compressTarGz(_ sender: Any?) { send(.archive(.compress(.tarGz)), for: selection()) }
    @objc func compress7z(_ sender: Any?) { send(.archive(.compress(.sevenZ)), for: selection()) }
    @objc func compressTarXz(_ sender: Any?) { send(.archive(.compress(.tarXz)), for: selection()) }
    @objc func compressTarBz2(_ sender: Any?) { send(.archive(.compress(.tarBz2)), for: selection()) }
    @objc func compressTar(_ sender: Any?) { send(.archive(.compress(.tar)), for: selection()) }
    @objc func extract(_ sender: Any?) { send(.archive(.extract), for: selection()) }

    private func transferToFavorite(_ operation: FinderTransfer, sender: Any?) {
        guard let id = menuID(for: sender), favorites.contains(where: { $0.id == id }) else { return }
        send(.transferToFavorite(operation, id), for: selection())
    }

    @objc func openFavorite(_ sender: Any?) {
        guard let id = menuID(for: sender), favorites.contains(where: { $0.id == id }),
              let source = controller.targetedURL() ?? selection().first else { return }
        send(.openFavorite(id), for: [source])
    }

    @objc func openFolderWithApp(_ sender: Any?) { openWithApp(sender, items: targetedFolder()) }
    @objc func openSelectionWithApp(_ sender: Any?) { openWithApp(sender, items: selection()) }

    private func openWithApp(_ sender: Any?, items: [URL]) {
        guard let id = menuID(for: sender), apps.contains(where: { $0.id == id }) else { return }
        send(.openWith(id), for: items)
    }

    private func send(_ action: FinderAction, for urls: [URL]) {
        guard let request = scope?.request(action, for: urls)?.url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = [FinderActionRequest.launchArgument]
        configuration.activates = action.needsInteraction
        configuration.addsToRecentItems = false
        NSWorkspace.shared.open([request], withApplicationAt: containingApp, configuration: configuration) {
            [logger] _, error in
            if let error = error as NSError? {
                logger.error("Could not open PawShot for Finder action: \(error.domain, privacy: .public) \(error.code)")
            }
        }
    }
}
