import AppKit
import FinderSync
import SwiftUI
import UniformTypeIdentifiers

struct FinderFavorite: Codable, Identifiable {
    var id = UUID()
    let directory: URL
    var systemTitle: String?
    var symbol = "folder"

    var title: String { systemTitle.map { L($0) } ?? directory.lastPathComponent }
    var menuEntry: FinderMenuFavorite { FinderMenuFavorite(id: id, title: title, symbol: symbol) }

    static func standardDirectories() -> [Self] {
        let entries: [(FileManager.SearchPathDirectory, String, String, UUID)] = [
            (.desktopDirectory, "桌面", "desktopcomputer", UUID(uuidString: "90DDD032-249F-40C6-9965-0604C29B7553")!),
            (.documentDirectory, "文稿", "folder", UUID(uuidString: "90DDD032-249F-40C6-9965-0604C29B7554")!),
            (.downloadsDirectory, "下载", "arrow.down.circle", UUID(uuidString: "90DDD032-249F-40C6-9965-0604C29B7555")!),
        ]
        return entries.compactMap { kind, title, symbol, id in
            FileManager.default.urls(for: kind, in: .userDomainMask).first.map {
                Self(id: id, directory: $0, systemTitle: title, symbol: symbol)
            }
        }
    }
}

enum FinderCoverage: String, CaseIterable {
    case selectedFolder, allFolders

    var title: String { self == .allFolders ? "所有文件夹" : "指定文件夹" }
}

@MainActor
final class FinderActionsCoordinator: NSObject, ObservableObject, NSWindowDelegate {
    private static let grantKey = "finderMarkdown.folderGrant"
    private static let allFoldersKey = "finderActions.allFoldersID"
    private static let menuDepthKey = "finderActions.menuDepth"
    private static let favoritesKey = "finderActions.favoriteFolders"
    private static let appsKey = "finderActions.openWithApps"

    var onStatusToast: ((String, String?, Bool) -> Void)?

    @Published private var grant = UserDefaults.standard.data(forKey: grantKey)
        .flatMap { try? PropertyListDecoder().decode(FinderFolderGrant.self, from: $0) }
    @Published private var allFoldersID = UserDefaults.standard.string(forKey: allFoldersKey).flatMap(UUID.init(uuidString:))
    @Published private(set) var extensionEnabled = false
    @Published private(set) var fullDiskAccessGranted = false
    @Published private(set) var settingsError: String?
    @Published var menuDepth = FinderMenuDepth(rawValue: UserDefaults.standard.integer(forKey: menuDepthKey)) ?? .two {
        didSet {
            guard menuDepth != oldValue else { return }
            UserDefaults.standard.set(menuDepth.rawValue, forKey: Self.menuDepthKey)
            publishSettings()
        }
    }
    @Published private(set) var favorites = UserDefaults.standard.data(forKey: favoritesKey)
        .flatMap { try? PropertyListDecoder().decode([FinderFavorite].self, from: $0) } ?? FinderFavorite.standardDirectories()
    @Published private(set) var apps = UserDefaults.standard.data(forKey: appsKey)
        .flatMap { try? PropertyListDecoder().decode([FinderApp].self, from: $0) } ?? []
    private var isRestoringConfiguration = false
    private var picker: NSOpenPanel?
    private(set) var window: NSPanel?
    private(set) var pendingFileOperation: Task<Void, Never>?
    private var cutPaths: [FinderRelativePath] = []
    private var cutScopeID: UUID?

    var selectedFolder: URL? { grant?.scope.directory }
    var coverage: FinderCoverage { allFoldersID == nil ? .selectedFolder : .allFolders }
    private var activeScope: FinderScope? { allFoldersID.map(FinderScope.allFolders(id:)) ?? grant?.scope }

    func setCoverage(_ coverage: FinderCoverage) {
        guard coverage != self.coverage else { return }
        let id = coverage == .allFolders ? UUID() : nil
        UserDefaults.standard.set(id?.uuidString, forKey: Self.allFoldersKey)
        allFoldersID = id
        settingsError = nil
        publishSettings()
    }

    func openDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func activeGrant() throws -> FinderFolderGrant {
        if let allFoldersID { return try FinderFiles.allFoldersGrant(id: allFoldersID) }
        guard let grant else { throw FinderFileError.unavailableFolder }
        return grant
    }

    func refreshExtensionStatus() {
        let enabled = FIFinderSyncController.isExtensionEnabled
        if extensionEnabled != enabled { extensionEnabled = enabled }
        let diskAccess = Self.probeFullDiskAccess()
        if fullDiskAccessGranted != diskAccess { fullDiskAccessGranted = diskAccess }
    }

    nonisolated static var fullDiskAccessProbePaths: [String] {
        let home = NSHomeDirectory() as NSString
        return [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
            home.appendingPathComponent("Library/Safari/Bookmarks.plist"),
            home.appendingPathComponent("Library/Mail")
        ]
    }

    /// Passive read-only probe for macOS Full Disk Access without triggering any TCC prompt.
    /// Checks the system TCC database first because `~/Library/.../TCC.db` may not exist on macOS 15.
    nonisolated static func probeFullDiskAccess(paths: [String] = fullDiskAccessProbePaths) -> Bool {
        for path in paths {
            let fd = Darwin.open(path, O_RDONLY)
            if fd >= 0 {
                Darwin.close(fd)
                return true
            }
        }
        return false
    }

    func manageExtension() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    func restoreConfiguration(coverage: FinderCoverage, menuDepth: FinderMenuDepth,
                              favorites: [FinderFavorite]?, apps: [FinderApp]?) throws {
        // Encode everything before changing any preferences. Folder grants are never read from JSON.
        let restoredFavorites = favorites.map { folders in folders.map { folder in
            var result = folder
            if let existing = self.favorites.first(where: { $0.directory == folder.directory }) {
                result.id = existing.id
            }
            return result
        } }
        let restoredApps = apps.map { imported in imported.map { app in
            var result = app
            if let existing = self.apps.first(where: { $0.isSameApp(as: app) }) { result.id = existing.id }
            return result
        } }
        let foldersData = try restoredFavorites.map { try PropertyListEncoder().encode($0) }
        let appsData = try restoredApps.map { try PropertyListEncoder().encode($0) }
        isRestoringConfiguration = true
        defer {
            isRestoringConfiguration = false
            publishSettings()
        }
        setCoverage(coverage)
        if self.menuDepth != menuDepth { self.menuDepth = menuDepth }
        if let foldersData, let restoredFavorites {
            UserDefaults.standard.set(foldersData, forKey: Self.favoritesKey)
            self.favorites = restoredFavorites
        }
        if let appsData, let restoredApps {
            UserDefaults.standard.set(appsData, forKey: Self.appsKey)
            self.apps = restoredApps
        }
    }

    func publishSettings() {
        guard !isRestoringConfiguration else { return }
        let cutCount = (cutScopeID == activeScope?.id) ? cutPaths.count : 0
        FinderMenuSettings(scope: activeScope, language: .stored, depth: menuDepth,
                           favorites: favorites.map(\.menuEntry), apps: apps.map(\.menuEntry),
                           cutItemCount: cutCount).publish()
    }

    func addFavorite() {
        chooseFolder(initial: selectedFolder, title: "常用目录", prompt: "添加目录", parent: NSApp.keyWindow) { [weak self] folder in
            guard let self else { return }
            let directory = folder.resolvingSymlinksInPath().standardizedFileURL
            guard !self.favorites.contains(where: { $0.directory.standardizedFileURL.path == directory.path }) else { return }
            self.saveFavorites(self.favorites + [FinderFavorite(directory: directory)])
        }
    }

    func removeFavorite(_ id: UUID) {
        saveFavorites(favorites.filter { $0.id != id })
    }

    private func saveFavorites(_ folders: [FinderFavorite]) {
        guard let data = try? PropertyListEncoder().encode(folders) else { return }
        UserDefaults.standard.set(data, forKey: Self.favoritesKey)
        favorites = folders
        publishSettings()
    }

    func addApps() {
        choose(title: "选择应用", prompt: "添加", parent: NSApp.keyWindow, configure: { panel in
            panel.allowedContentTypes = [.applicationBundle]
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = true
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        }) { [weak self] urls in
            guard let self else { return }
            var apps = self.apps
            for app in urls.compactMap(FinderApp.init(bundleAt:)) where !apps.contains(where: { $0.isSameApp(as: app) }) {
                apps.append(app)
            }
            self.saveApps(apps)
        }
    }

    func removeApp(_ id: UUID) {
        saveApps(apps.filter { $0.id != id })
    }

    private func saveApps(_ apps: [FinderApp]) {
        guard let data = try? PropertyListEncoder().encode(apps) else { return }
        UserDefaults.standard.set(data, forKey: Self.appsKey)
        self.apps = apps
        publishSettings()
    }

    func selectFolder() {
        chooseFolder(initial: selectedFolder, title: "操作文件夹", prompt: "授权此文件夹",
                     parent: NSApp.keyWindow) { [weak self] folder in
            guard let self else { return }
            do {
                let grant = try FinderFiles.grant(for: folder)
                let data = try PropertyListEncoder().encode(grant)
                UserDefaults.standard.set(data, forKey: Self.grantKey)
                self.grant = grant
                self.settingsError = nil
                self.publishSettings()
            } catch {
                self.settingsError = error.localizedDescription
            }
        }
    }

    func clearFolder() {
        UserDefaults.standard.removeObject(forKey: Self.grantKey)
        grant = nil
        settingsError = nil
        publishSettings()
    }

    func handle(_ request: FinderActionRequest, copyText: (String) throws -> Void) {
        guard request.scopeID == activeScope?.id, FIFinderSyncController.isExtensionEnabled else { return }
        do {
            let grant = try activeGrant()
            switch request.action {
            case .create(let format):
                guard let firstPath = request.paths.first else { return }
                let destination = try FinderFiles.destination(at: firstPath, in: grant)
                presentName(format: format, destination: destination)
            case .createCustom:
                guard let firstPath = request.paths.first else { return }
                let destination = try FinderFiles.destination(at: firstPath, in: grant)
                presentCustomFileName(destination: destination)
            case .toggleHiddenFiles:
                toggleFinderHiddenFiles()
            case .copyPaths, .copyNames:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                let lines = items.map { request.action == .copyPaths ? $0.url.path : $0.url.lastPathComponent }
                try copyText(lines.joined(separator: "\n"))
            case .openTerminal:
                guard let firstPath = request.paths.first else { return }
                let item = try FinderFiles.item(at: firstPath, in: grant)
                let folder = try FinderFiles.terminalFolder(for: item, in: grant)
                openTerminal(at: folder)
            case .cut:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                cutPaths = items.map(\.path)
                cutScopeID = grant.scope.id
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects(items.map { $0.url as NSURL })
                publishSettings()
            case .pasteCut:
                guard pendingFileOperation == nil else {
                    presentError(L("请等当前的文件操作完成。"))
                    return
                }
                guard cutScopeID == grant.scope.id, !cutPaths.isEmpty else {
                    presentError(L("没有待粘贴的剪切项目。"))
                    return
                }
                guard let firstPath = request.paths.first else { return }
                let destination = try FinderFiles.destination(at: firstPath, in: grant)
                let pathsToMove = cutPaths
                cutPaths = []
                cutScopeID = nil
                publishSettings()
                performFileOperation {
                    let items = try pathsToMove.map { try FinderFiles.item(at: $0, in: grant) }
                    let target = try FinderFiles.grant(for: destination.url, localVolumeOnly: !grant.scope.coversAllFolders)
                    return try FinderFiles.transfer(.move, items: items, from: grant, to: target)
                }
            case .sendShortcutToDesktop:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    try FinderFiles.sendShortcutsToDesktop(items: items, in: grant)
                }
            case .airDrop:
                let urls = try request.paths.map { try FinderFiles.item(at: $0, in: grant).url }
                performAirDrop(urls: urls)
            case .newFolderFromName:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    let folder = try FinderFiles.newFolderFromName(items: items, in: grant)
                    return [folder]
                }
            case .showFileInfo:
                guard let firstPath = request.paths.first else { return }
                let item = try FinderFiles.item(at: firstPath, in: grant)
                presentFileInfo(item: item, in: grant)
            case .setIconPreset(let preset):
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                let icon = Self.renderFolderIcon(preset: preset)
                applyIcon(icon, to: items.map(\.url))
            case .setCustomIcon:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                presentCustomIconPicker(for: items.map(\.url))
            case .resetIcon:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                applyIcon(nil, to: items.map(\.url))
            case .grantWritePermission:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    _ = try FinderFiles.grantWritePermission(items: items, in: grant)
                    return []
                }
            case .hideItems:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    _ = try FinderFiles.setItemsHidden(true, items: items, in: grant)
                    return []
                }
            case .unhideItems:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    try FinderFiles.setItemsHidden(false, items: items, in: grant)
                }
            case .toggleExtensionHidden:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    _ = try FinderFiles.toggleExtensionsHidden(items: items, in: grant)
                    return []
                }
            case .fixGarbledNames:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                presentGarbledNamesFix(items: items, in: grant)
            case .transfer(let operation):
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                presentTransfer(operation, items: items, source: grant)
            case .transferToFavorite(let operation, let id):
                guard let destination = favorites.first(where: { $0.id == id })?.directory,
                      (try? destination.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                    presentError(L("常用目录已移动或不可用。"))
                    return
                }
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                performFileOperation {
                    let target = try FinderFiles.grant(for: destination, localVolumeOnly: !grant.scope.coversAllFolders)
                    return try FinderFiles.transfer(operation, items: items, from: grant, to: target)
                }
            case .archive(let operation):
                let paths = request.paths
                performFileOperation {
                    let items = try paths.map { try FinderFiles.item(at: $0, in: grant) }
                    return try FinderFiles.archive(operation, items: items, in: grant)
                }
            case .permanentDelete:
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant) }
                presentPermanentDelete(items: items, in: grant)
            case .openFavorite(let id):
                guard let folder = favorites.first(where: { $0.id == id })?.directory,
                      try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
                      NSWorkspace.shared.open(folder) else {
                    presentError(L("常用目录已移动或不可用。"))
                    return
                }
            case .openWith(let id):
                guard let app = apps.first(where: { $0.id == id })?.resolvedURL() else {
                    throw FinderAppError.unavailable
                }
                let items = try request.paths.map { try FinderFiles.item(at: $0, in: grant).url }
                open(items, with: app, addsToRecentItems: true)
            }
        } catch {
            presentError(error.localizedDescription)
        }
    }

    private func presentName(format: FinderFileFormat, destination: FinderDestination) {
        // A prompt left from an earlier request is bound to another folder or
        // format; replace it instead of bringing it back for this one.
        window?.close()

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 190),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        panel.title = L(format.windowTitle)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: FinderNameView(
            directory: destination.url,
            format: format,
            onCreate: { [weak self] input in
                guard let self, self.window != nil,
                      FIFinderSyncController.isExtensionEnabled else {
                    throw FinderFileError.unavailableFolder
                }
                let grant = try self.activeGrant()
                let file = try FinderFiles.create(named: input, format: format, at: destination, in: grant)
                self.window?.close()
                NSWorkspace.shared.activateFileViewerSelecting([file])
            },
            onCancel: { [weak self] in self?.window?.close() }
        ).environment(\.locale, AppLanguage.stored.locale))
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func presentCustomFileName(destination: FinderDestination) {
        window?.close()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 215),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        panel.title = L("新建自定义后缀文件")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: FinderCustomFileView(
            directory: destination.url,
            onCreate: { [weak self] name, ext in
                guard let self, self.window != nil,
                      FIFinderSyncController.isExtensionEnabled else {
                    throw FinderFileError.unavailableFolder
                }
                let grant = try self.activeGrant()
                let file = try FinderFiles.createCustom(named: name, extension: ext, at: destination, in: grant)
                self.window?.close()
                NSWorkspace.shared.activateFileViewerSelecting([file])
            },
            onCancel: { [weak self] in self?.window?.close() }
        ).environment(\.locale, AppLanguage.stored.locale))
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func toggleFinderHiddenFiles() {
        let current = Self.isShowingFinderHiddenFiles()
        let next = !current
        Task.detached(priority: .userInitiated) {
            let write = Process()
            write.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            write.arguments = ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", next ? "true" : "false"]
            try? write.run()
            write.waitUntilExit()

            let restart = Process()
            restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            restart.arguments = ["Finder"]
            try? restart.run()
            restart.waitUntilExit()
        }
    }

    private static func isShowingFinderHiddenFiles() -> Bool {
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

    private func openTerminal(at folder: URL) {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            presentError(L("找不到终端应用。"))
            return
        }
        open([folder], with: terminal, addsToRecentItems: false)
    }

    private func open(_ items: [URL], with app: URL, addsToRecentItems: Bool) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = addsToRecentItems
        NSWorkspace.shared.open(items, withApplicationAt: app, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in self?.presentError(error.localizedDescription) }
        }
    }

    private func presentTransfer(_ operation: FinderTransfer, items: [FinderSelectedItem], source: FinderFolderGrant) {
        guard pendingFileOperation == nil, let first = items.first else {
            presentError(L("请等当前的文件操作完成。"))
            return
        }
        chooseFolder(initial: first.url.deletingLastPathComponent(), title: operation.pickerTitle,
                     prompt: operation.confirmationTitle, parent: nil) { [weak self] destination in
            guard let self else { return }
            guard self.activeScope?.id == source.scope.id, FIFinderSyncController.isExtensionEnabled else {
                self.presentError(FinderFileError.unavailableFolder.localizedDescription)
                return
            }
            self.performFileOperation {
                let target = try FinderFiles.grant(for: destination, localVolumeOnly: !source.scope.coversAllFolders)
                return try FinderFiles.transfer(operation, items: items, from: source, to: target)
            }
        }
    }

    private func presentPermanentDelete(items: [FinderSelectedItem], in grant: FinderFolderGrant) {
        guard pendingFileOperation == nil, !items.isEmpty else {
            presentError(L("请等当前的文件操作完成。"))
            return
        }
        let title: String
        let message: String
        if items.count == 1 {
            title = String(format: L("彻底删除「%@」？"), items[0].url.lastPathComponent)
            message = L("此操作将直接从磁盘永久删除，不会移入废纸篓，且无法撤销。")
        } else {
            title = String(format: L("彻底删除所选的 %ld 个项目？"), items.count)
            let preview = items.prefix(5).map { "• \($0.url.lastPathComponent)" }.joined(separator: "\n")
            let suffix = items.count > 5 ? "\n…" : ""
            message = "\(L("此操作将直接从磁盘永久删除，不会移入废纸篓，且无法撤销。"))\n\n\(preview)\(suffix)"
        }
        SystemActionDialogController.shared.show(
            title: title,
            message: message,
            primaryTitle: L("彻底删除"),
            secondaryTitle: L("取消"),
            isDestructive: true
        ) { [weak self] in
            guard let self else { return }
            guard self.activeScope?.id == grant.scope.id, FIFinderSyncController.isExtensionEnabled else {
                self.presentError(FinderFileError.unavailableFolder.localizedDescription)
                return
            }
            self.performFileOperation {
                try FinderFiles.permanentlyDelete(items: items, in: grant)
                return []
            }
        }
    }

    private func performFileOperation(_ operation: @escaping @Sendable () throws -> [URL]) {
        guard pendingFileOperation == nil else {
            presentError(L("请等当前的文件操作完成。"))
            return
        }
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        pendingFileOperation = Task { [weak self] in
            let result = await worker.result
            guard let self else { return }
            self.pendingFileOperation = nil
            switch result {
            case .success(let urls):
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            case .failure(let error):
                self.presentError(error.localizedDescription)
            }
        }
    }

    private func chooseFolder(initial: URL?, title: String, prompt: String, parent: NSWindow?,
                              onSelection: @escaping (URL) -> Void) {
        choose(title: title, prompt: prompt, parent: parent, configure: { panel in
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.directoryURL = initial
        }) { urls in
            if let folder = urls.first { onSelection(folder) }
        }
    }

    /// Shows one open panel at a time; a second request brings back the first.
    private func choose(title: String, prompt: String, parent: NSWindow?, configure: (NSOpenPanel) -> Void,
                        onSelection: @escaping ([URL]) -> Void) {
        guard picker == nil else {
            picker?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let panel = NSOpenPanel()
        configure(panel)
        panel.title = L(title)
        panel.prompt = L(prompt)
        picker = panel
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self, weak panel] result in
            let urls = panel?.urls ?? []
            self?.picker = nil
            if result == .OK, !urls.isEmpty { onSelection(urls) }
        }
        if let parent {
            panel.beginSheetModal(for: parent, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func performAirDrop(urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            presentError(L("当前系统不支持隔空投送。"))
            return
        }
        guard service.canPerform(withItems: urls) else {
            presentError(L("所选项目无法通过隔空投送发送。"))
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    private func applyIcon(_ image: NSImage?, to urls: [URL]) {
        let workspace = NSWorkspace.shared
        var failed = 0
        for url in urls {
            if !workspace.setIcon(image, forFile: url.path, options: []) {
                failed += 1
            }
        }
        if failed > 0 {
            presentError(L("部分项目无法修改图标，请检查写入权限。"))
        }
    }

    private func presentCustomIconPicker(for urls: [URL]) {
        choose(title: "选择自定义图标图片", prompt: "设为图标", parent: nil, configure: { panel in
            panel.allowedContentTypes = [.image, .icns]
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
        }) { [weak self] picked in
            guard let self, let imageURL = picked.first,
                  let image = NSImage(contentsOf: imageURL) else {
                self?.presentError(L("无法读取所选图标图片。"))
                return
            }
            self.applyIcon(image, to: urls)
        }
    }

    private static func renderFolderIcon(preset: FinderFolderIconPreset) -> NSImage {
        let size = NSSize(width: 512, height: 512)
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }

        let topColor = NSColor(srgbRed: preset.rgbTop.0, green: preset.rgbTop.1, blue: preset.rgbTop.2, alpha: 1)
        let bottomColor = NSColor(srgbRed: preset.rgbBottom.0, green: preset.rgbBottom.1, blue: preset.rgbBottom.2, alpha: 1)
        let tabColor = topColor.blended(withFraction: 0.18, of: .black) ?? topColor

        // Back folder plate with tab
        let backPath = NSBezierPath()
        backPath.move(to: NSPoint(x: 42, y: 110))
        backPath.line(to: NSPoint(x: 42, y: 394))
        backPath.curve(to: NSPoint(x: 78, y: 430), controlPoint1: NSPoint(x: 42, y: 418), controlPoint2: NSPoint(x: 56, y: 430))
        backPath.line(to: NSPoint(x: 188, y: 430))
        backPath.curve(to: NSPoint(x: 230, y: 400), controlPoint1: NSPoint(x: 212, y: 430), controlPoint2: NSPoint(x: 220, y: 412))
        backPath.line(to: NSPoint(x: 244, y: 382))
        backPath.line(to: NSPoint(x: 434, y: 382))
        backPath.curve(to: NSPoint(x: 470, y: 346), controlPoint1: NSPoint(x: 456, y: 382), controlPoint2: NSPoint(x: 470, y: 368))
        backPath.line(to: NSPoint(x: 470, y: 110))
        backPath.close()
        tabColor.setFill()
        backPath.fill()

        // Front rounded folder body with subtle shadow & glossy gradient
        let bodyRect = NSRect(x: 42, y: 74, width: 428, height: 282)
        let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 34, yRadius: 34)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.set()
        topColor.setFill()
        bodyPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGradient(starting: topColor, ending: bottomColor)?.draw(in: bodyPath, angle: -90)

        // Subtle top inner highlight line
        NSColor.white.withAlphaComponent(0.32).setStroke()
        let rim = NSBezierPath(roundedRect: bodyRect.insetBy(dx: 2, dy: 2), xRadius: 32, yRadius: 32)
        rim.lineWidth = 3
        rim.stroke()

        return image
    }

    private func presentFileInfo(item: FinderSelectedItem, in grant: FinderFolderGrant) {
        window?.close()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        panel.title = "\(L("文件信息")) · \(item.url.lastPathComponent)"
        panel.minSize = NSSize(width: 440, height: 340)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.contentView = NSHostingView(
            rootView: FinderFileInfoView(
                item: item,
                grant: grant,
                onReveal: { NSWorkspace.shared.activateFileViewerSelecting([item.url]) },
                onGrantWrite: { [weak self] in
                    Task.detached(priority: .userInitiated) {
                        do {
                            _ = try FinderFiles.grantWritePermission(items: [item], in: grant)
                        } catch {
                            await MainActor.run { [weak self] in
                                self?.presentError(error.localizedDescription)
                            }
                        }
                    }
                },
                onClose: { [weak self] in self?.window?.close() }
            )
            .environment(\.locale, AppLanguage.stored.locale)
        )
        panel.center()
        window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func presentGarbledNamesFix(items: [FinderSelectedItem], in grant: FinderFolderGrant) {
        guard pendingFileOperation == nil, !items.isEmpty else {
            presentError(L("请等当前的文件操作完成。"))
            return
        }
        Task.detached(priority: .userInitiated) {
            do {
                let suggestions = try FinderFiles.findGarbledNames(in: items, grant: grant)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard !suggestions.isEmpty else {
                        if let onStatusToast = self.onStatusToast {
                            onStatusToast(L("未检测到乱码文件名"), L("所选项目的名称编码正常，无需修复。"), false)
                        } else {
                            SystemActionDialogController.shared.show(
                                title: L("未检测到乱码文件名"),
                                message: L("所选项目的名称编码正常，无需修复。"),
                                primaryTitle: L("知道了"),
                                secondaryTitle: nil,
                                isDestructive: false,
                                onConfirm: {}
                            )
                        }
                        return
                    }
                    let title = String(format: L("发现 %ld 个可修复的乱码文件名"), suggestions.count)
                    let preview = suggestions.prefix(8).map {
                        "• \($0.originalName)  →  \($0.suggestedName)  [\($0.encodingLabel)]"
                    }.joined(separator: "\n")
                    let suffix = suggestions.count > 8 ? "\n…" : ""
                    SystemActionDialogController.shared.show(
                        title: title,
                        message: preview + suffix,
                        primaryTitle: L("确认修复"),
                        secondaryTitle: L("取消"),
                        isDestructive: false
                    ) { [weak self] in
                        guard let self else { return }
                        guard self.activeScope?.id == grant.scope.id, FIFinderSyncController.isExtensionEnabled else {
                            self.presentError(FinderFileError.unavailableFolder.localizedDescription)
                            return
                        }
                        self.performFileOperation {
                            try FinderFiles.applyGarbledNameFixes(suggestions, in: grant)
                        }
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.presentError(error.localizedDescription)
                }
            }
        }
    }

    private func presentError(_ message: String) {
        if let onStatusToast {
            onStatusToast(L("访达操作失败"), message, true)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("访达操作失败")
        alert.informativeText = message
        alert.addButton(withTitle: L("关闭"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func cancel(in eventWindow: NSWindow?) -> Bool {
        guard let window, window === eventWindow else { return false }
        window.close()
        return true
    }

    /// Called when PawShot loses focus. The name prompt would only be hidden
    /// and AppKit would show it again with the next unrelated feature, so the
    /// request is cancelled, like clicking outside a popover.
    func dismissPrompts() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

private struct FinderNameView: View {
    let directory: URL
    let format: FinderFileFormat
    let onCreate: (String) throws -> Void
    let onCancel: () -> Void
    @StoredState private var name = ""
    @StoredState private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(directory.path, systemImage: "folder")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(directory.path)

            HStack(spacing: 8) {
                TextField("文件名", text: $name, prompt: Text("文件名"))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($nameFocused)
                    .onSubmit(create)
                    .onChange(of: name) { _, _ in errorMessage = nil }
                Text("." + format.rawValue)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.danger)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("创建", action: create)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
        .tint(Palette.accent)
        .onAppear { nameFocused = true }
    }

    private func create() {
        do { try onCreate(name) }
        catch {
            errorMessage = error.localizedDescription
            nameFocused = true
        }
    }
}

private struct FinderCustomFileView: View {
    let directory: URL
    let onCreate: (String, String) throws -> Void
    let onCancel: () -> Void
    @StoredState private var name = ""
    @StoredState private var fileExtension = ""
    @StoredState private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field { case name, ext }

    private var previewFilename: String? {
        try? FinderFiles.customFilename(name: name, extension: fileExtension)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(directory.path, systemImage: "folder")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(directory.path)

            HStack(spacing: 6) {
                TextField("文件名（可留空建 .env）", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($focusedField, equals: .name)
                    .onSubmit(create)
                    .onChange(of: name) { _, _ in errorMessage = nil }
                Text(".")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                TextField("后缀名，如 toml", text: $fileExtension)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .frame(width: 130)
                    .focused($focusedField, equals: .ext)
                    .onSubmit(create)
                    .onChange(of: fileExtension) { _, _ in errorMessage = nil }
            }

            if let previewFilename {
                Text("\(L("将创建"))：\(previewFilename)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.danger)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("创建", action: create)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(previewFilename == nil)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
        .tint(Palette.accent)
        .onAppear { focusedField = .name }
    }

    private func create() {
        do { try onCreate(name, fileExtension) }
        catch {
            errorMessage = error.localizedDescription
            focusedField = .name
        }
    }
}

private struct FinderFileInfoView: View {
    let item: FinderSelectedItem
    let grant: FinderFolderGrant
    let onReveal: () -> Void
    let onGrantWrite: () -> Void
    let onClose: () -> Void

    @StoredState private var info: FinderFiles.FileInfoSnapshot?
    @StoredState private var errorMessage: String?
    @StoredState private var copiedField: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.url.lastPathComponent)
                        .font(.system(size: 14.5, weight: .bold))
                        .lineLimit(2)
                    Text(info?.kindDescription ?? L("正在读取文件信息…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.secondaryInk)
                }
                Spacer()
            }

            Divider()

            if let info {
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 9) {
                        infoRow(label: L("位置"), value: info.path, copyKey: "path")
                        infoRow(
                            label: L("大小"),
                            value: formattedSize(info),
                            copyKey: nil
                        )
                        infoRow(
                            label: L("权限"),
                            value: "\(info.permissionsText) (\(info.permissionsOctal)) · \(info.isWritable ? L("可读写") : L("只读"))",
                            copyKey: nil
                        )
                        if let created = info.createdAt {
                            infoRow(label: L("创建时间"), value: Self.dateFormatter.string(from: created), copyKey: nil)
                        }
                        if let modified = info.modifiedAt {
                            infoRow(label: L("修改时间"), value: Self.dateFormatter.string(from: modified), copyKey: nil)
                        }
                        if let md5 = info.md5Hex {
                            infoRow(label: "MD5", value: md5, copyKey: "md5", monospaced: true)
                        }
                        if let sha = info.sha256Hex {
                            infoRow(label: "SHA-256", value: sha, copyKey: "sha256", monospaced: true)
                        } else if info.hashSkippedTooLarge {
                            infoRow(label: "SHA-256", value: L("文件超过 256 MB，已跳过哈希计算"), copyKey: nil)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.danger)
                Spacer()
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在计算大小与校验和…"))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondaryInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack(spacing: 8) {
                Button(L("在访达中显示"), action: onReveal)
                    .buttonStyle(QuietButton())
                if let info, !info.isWritable {
                    Button(L("授予写入权限")) {
                        onGrantWrite()
                        loadInfo()
                    }
                    .buttonStyle(QuietButton())
                }
                Spacer()
                Button(L("关闭"), action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(AccentButton())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .onAppear { loadInfo() }
    }

    private func infoRow(label: String, value: String, copyKey: String?, monospaced: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 68, alignment: .trailing)
            Text(value)
                .font(monospaced ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let copyKey {
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(value, forType: .string)
                    copiedField = copyKey
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                        if copiedField == copyKey { copiedField = nil }
                    }
                } label: {
                    Image(systemName: copiedField == copyKey ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(copiedField == copyKey ? Palette.accent : Palette.muted)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                .help(L("复制"))
            }
        }
    }

    private func formattedSize(_ info: FinderFiles.FileInfoSnapshot) -> String {
        let formatted = ByteCountFormatter.string(fromByteCount: Int64(min(info.totalBytes, UInt64(Int64.max))), countStyle: .file)
        if let count = info.childCount {
            return "\(formatted) (\(String(format: L("共 %d 项"), count)))"
        }
        return "\(formatted) (\(info.totalBytes) B)"
    }

    private func loadInfo() {
        let targetItem = item
        let targetGrant = grant
        Task.detached(priority: .userInitiated) {
            do {
                let snapshot = try FinderFiles.inspectFileInfo(item: targetItem, in: targetGrant)
                await MainActor.run { info = snapshot }
            } catch {
                await MainActor.run { errorMessage = error.localizedDescription }
            }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()
}
