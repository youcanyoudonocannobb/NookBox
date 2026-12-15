import Foundation

enum FinderFileFormat: String, CaseIterable, Sendable {
    // Text & documents
    case text = "txt"
    case markdown = "md"
    case rtf = "rtf"
    // Office documents
    case docx = "docx"
    case xlsx = "xlsx"
    case pptx = "pptx"
    // Data & config
    case json = "json"
    case yaml = "yaml"
    case xml = "xml"
    case csv = "csv"
    case sql = "sql"
    // Web & scripts
    case html = "html"
    case css = "css"
    case js = "js"
    case ts = "ts"
    case py = "py"
    case sh = "sh"

    var group: Int {
        switch self {
        case .text, .markdown, .rtf: return 0
        case .docx, .xlsx, .pptx: return 1
        case .json, .yaml, .xml, .csv, .sql: return 2
        case .html, .css, .js, .ts, .py, .sh: return 3
        }
    }

    var iconKey: String {
        switch self {
        case .text: return "doc.text"
        case .markdown: return "doc.richtext"
        case .rtf: return "text.document"
        case .docx: return "file.docx"
        case .xlsx: return "file.xlsx"
        case .pptx: return "file.pptx"
        case .json: return "curlybraces"
        case .yaml: return "file.yaml"
        case .xml: return "file.xml"
        case .csv: return "tablecells"
        case .sql: return "file.sql"
        case .html: return "file.html"
        case .css: return "file.css"
        case .js: return "file.js"
        case .ts: return "file.ts"
        case .py: return "file.py"
        case .sh: return "file.sh"
        }
    }

    var menuTitle: String {
        switch self {
        case .text: return "纯文本 (.txt)"
        case .markdown: return "Markdown (.md)"
        case .rtf: return "富文本 (.rtf)"
        case .docx: return "Word 文档 (.docx)"
        case .xlsx: return "Excel 表格 (.xlsx)"
        case .pptx: return "PPT 演示文稿 (.pptx)"
        case .json: return "JSON (.json)"
        case .yaml: return "YAML (.yaml)"
        case .xml: return "XML (.xml)"
        case .csv: return "CSV (.csv)"
        case .sql: return "SQL (.sql)"
        case .html: return "HTML (.html)"
        case .css: return "CSS (.css)"
        case .js: return "JavaScript (.js)"
        case .ts: return "TypeScript (.ts)"
        case .py: return "Python (.py)"
        case .sh: return "Shell 脚本 (.sh)"
        }
    }

    var windowTitle: String {
        switch self {
        case .text: return "新建纯文本"
        case .markdown: return "新建 Markdown"
        case .rtf: return "新建富文本"
        case .docx: return "新建 Word 文档"
        case .xlsx: return "新建 Excel 表格"
        case .pptx: return "新建 PPT 演示文稿"
        case .json: return "新建 JSON"
        case .yaml: return "新建 YAML"
        case .xml: return "新建 XML"
        case .csv: return "新建 CSV"
        case .sql: return "新建 SQL"
        case .html: return "新建 HTML"
        case .css: return "新建 CSS"
        case .js: return "新建 JavaScript"
        case .ts: return "新建 TypeScript"
        case .py: return "新建 Python"
        case .sh: return "新建 Shell 脚本"
        }
    }

    var initialContents: Data {
        switch self {
        case .rtf:
            return Data("{\\rtf1\\ansi\\deff0\n}\n".utf8)
        case .json:
            return Data("{}\n".utf8)
        case .xml:
            return Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<root>\n</root>\n".utf8)
        case .html:
            return Data("<!DOCTYPE html>\n<html lang=\"zh-CN\">\n<head>\n  <meta charset=\"UTF-8\">\n  <title>Document</title>\n</head>\n<body>\n</body>\n</html>\n".utf8)
        case .py:
            return Data("#!/usr/bin/env python3\n".utf8)
        case .sh:
            return Data("#!/bin/bash\nset -euo pipefail\n".utf8)
        case .text, .markdown, .docx, .xlsx, .pptx, .yaml, .csv, .sql, .css, .js, .ts:
            return Data()
        }
    }
}

enum FinderTransfer: String, Sendable {
    case copy, move

    var pickerTitle: String { self == .copy ? "选择复制到的文件夹" : "选择移动到的文件夹" }
    var confirmationTitle: String { self == .copy ? "复制到这里" : "移动到这里" }
}

enum FinderArchiveFormat: String, CaseIterable, Sendable {
    case zip = "zip"
    case tarGz = "tar-gz"
    case sevenZ = "7z"
    case tarXz = "tar-xz"
    case tarBz2 = "tar-bz2"
    case tar = "tar"

    var fileExtension: String {
        switch self {
        case .zip: return ".zip"
        case .tarGz: return ".tar.gz"
        case .sevenZ: return ".7z"
        case .tarXz: return ".tar.xz"
        case .tarBz2: return ".tar.bz2"
        case .tar: return ".tar"
        }
    }

    var menuTitle: String {
        switch self {
        case .zip: return "ZIP (.zip)"
        case .tarGz: return "TAR.GZ (.tar.gz)"
        case .sevenZ: return "7Z (.7z)"
        case .tarXz: return "TAR.XZ (.tar.xz)"
        case .tarBz2: return "TAR.BZ2 (.tar.bz2)"
        case .tar: return "TAR (.tar)"
        }
    }

    var flatTitle: String {
        switch self {
        case .zip: return "压缩为 ZIP"
        case .tarGz: return "压缩为 TAR.GZ"
        case .sevenZ: return "压缩为 7Z"
        case .tarXz: return "压缩为 TAR.XZ"
        case .tarBz2: return "压缩为 TAR.BZ2"
        case .tar: return "压缩为 TAR"
        }
    }

    var stagingFilename: String { "compressed" + fileExtension }

    var tarArguments: [String] {
        switch self {
        case .zip: return ["-c", "--format", "zip"]
        case .tarGz: return ["-c", "-z"]
        case .sevenZ: return ["-c", "--format", "7zip"]
        case .tarXz: return ["-c", "-J"]
        case .tarBz2: return ["-c", "-j"]
        case .tar: return ["-c"]
        }
    }
}

enum FinderArchiveOperation: Equatable, Sendable {
    case compress(FinderArchiveFormat)
    case extract

    fileprivate var route: String {
        switch self {
        case .compress(let format): return "compress-" + format.rawValue
        case .extract: return "extract-archive"
        }
    }

    fileprivate init?(route: String) {
        if route == "extract-archive" {
            self = .extract
        } else if route.hasPrefix("compress-"),
                  let format = FinderArchiveFormat(rawValue: String(route.dropFirst(9))) {
            self = .compress(format)
        } else {
            return nil
        }
    }

    static func suffix(for name: String) -> String? {
        [".tar.gz", ".tar.bz2", ".tar.xz", ".zip", ".tgz", ".tbz2", ".txz", ".tar", ".7z", ".rar"]
            .first { name.lowercased().hasSuffix($0) && name.count > $0.count }
    }
}

enum FinderAction: Equatable {
    case create(FinderFileFormat)
    case createCustom
    case toggleHiddenFiles
    case copyPaths, copyNames, openTerminal
    case transfer(FinderTransfer)
    /// Copies or moves the selection directly into a user-configured favorite folder.
    case transferToFavorite(FinderTransfer, UUID)
    case archive(FinderArchiveOperation)
    case permanentDelete
    case openFavorite(UUID)
    /// Opens the selection with an app the user added in Settings.
    case openWith(UUID)

    var needsInteraction: Bool {
        switch self {
        case .create, .createCustom, .transfer, .permanentDelete: return true
        default: return false
        }
    }

    fileprivate var route: String {
        switch self {
        case .create(let format): return "new-" + format.rawValue
        case .createCustom: return "new-custom-file"
        case .toggleHiddenFiles: return "toggle-hidden-files"
        case .copyPaths: return "copy-paths"
        case .copyNames: return "copy-names"
        case .openTerminal: return "open-terminal"
        case .transfer(let operation): return operation.rawValue + "-into"
        case .transferToFavorite(let operation, let id):
            return operation.rawValue + "-to-favorite-" + id.uuidString.lowercased()
        case .archive(let operation): return operation.route
        case .permanentDelete: return "permanent-delete"
        case .openFavorite(let id): return "favorite-" + id.uuidString.lowercased()
        case .openWith(let id): return "open-with-" + id.uuidString.lowercased()
        }
    }

    fileprivate init?(route: String) {
        switch route {
        case "new-markdown": self = .create(.markdown)
        case "new-custom-file": self = .createCustom
        case "toggle-hidden-files": self = .toggleHiddenFiles
        case "copy-paths": self = .copyPaths
        case "copy-names": self = .copyNames
        case "open-terminal": self = .openTerminal
        case "copy-into": self = .transfer(.copy)
        case "move-into": self = .transfer(.move)
        case "permanent-delete": self = .permanentDelete
        default:
            if let operation = FinderArchiveOperation(route: route) {
                self = .archive(operation)
            } else if let id = Self.id(in: route, after: "copy-to-favorite-") {
                self = .transferToFavorite(.copy, id)
            } else if let id = Self.id(in: route, after: "move-to-favorite-") {
                self = .transferToFavorite(.move, id)
            } else if let id = Self.id(in: route, after: "favorite-") {
                self = .openFavorite(id)
            } else if let id = Self.id(in: route, after: "open-with-") {
                self = .openWith(id)
            } else {
                guard route.hasPrefix("new-"),
                      let format = FinderFileFormat(rawValue: String(route.dropFirst(4))) else { return nil }
                self = .create(format)
            }
        }
    }

    private static func id(in route: String, after prefix: String) -> UUID? {
        guard route.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(route.dropFirst(prefix.count)))
    }
}

struct FinderRelativePath: Hashable, Sendable {
    let components: [String]
    static let root = FinderRelativePath(components: [])

    private init(components: [String]) { self.components = components }

    init?(relativeString: String) {
        let components = relativeString.isEmpty ? [] : relativeString.components(separatedBy: "/")
        guard components.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && !$0.utf8.contains(0)
        }) else { return nil }
        self.init(components: components)
    }

    var relativeString: String { components.joined(separator: "/") }
    var parent: Self? {
        guard !components.isEmpty else { return nil }
        return Self(components: Array(components.dropLast()))
    }
    var name: String? { components.last }
}

struct FinderScope: Codable, Equatable, Sendable {
    let id: UUID
    let directory: URL

    static func allFolders(id: UUID) -> Self {
        Self(id: id, directory: URL(fileURLWithPath: "/", isDirectory: true))
    }

    var coversAllFolders: Bool { directory.standardizedFileURL.path == "/" }

    func relativePath(to item: URL) -> FinderRelativePath? {
        guard item.isFileURL, item.host == nil || item.host == "" || item.host == "localhost" else { return nil }
        let root = directory.standardizedFileURL.pathComponents
        let path = item.standardizedFileURL.pathComponents
        guard path.starts(with: root) else { return nil }
        return FinderRelativePath(relativeString: path.dropFirst(root.count).joined(separator: "/"))
    }

    func request(_ action: FinderAction, for urls: [URL]) -> FinderActionRequest? {
        let paths = urls.compactMap { relativePath(to: $0) }
        guard paths.count == urls.count else { return nil }
        return FinderActionRequest(scopeID: id, action: action, paths: paths)
    }
}

struct FinderActionRequest: Equatable {
    static let scheme = "pawshot-finder"
    static let launchArgument = "--finder-actions"
    let scopeID: UUID
    let action: FinderAction
    let paths: [FinderRelativePath]

    static func isFinderLaunch(_ arguments: [String]) -> Bool {
        arguments.contains(launchArgument) || arguments.contains("--finder-markdown")
    }

    fileprivate init?(scopeID: UUID, action: FinderAction, paths: [FinderRelativePath]) {
        guard !paths.isEmpty, paths.count <= 512, Set(paths).count == paths.count else { return nil }
        switch action {
        case .create, .openTerminal, .openFavorite:
            guard paths.count == 1 else { return nil }
        case .transfer, .transferToFavorite, .archive, .permanentDelete:
            guard !paths.contains(.root) else { return nil }
        default: break
        }
        self.scopeID = scopeID
        self.action = action
        self.paths = paths
    }

    init?(url: URL) {
        guard url.absoluteString.utf8.count <= 524_288,
              let route = URLComponents(url: url, resolvingAgainstBaseURL: false),
              route.scheme == Self.scheme, let host = route.host, let action = FinderAction(route: host),
              route.path.isEmpty, route.user == nil, route.password == nil, route.port == nil, route.fragment == nil,
              let items = route.queryItems, (2...513).contains(items.count),
              let scope = items.first, scope.name == "scope",
              let id = scope.value.flatMap(UUID.init(uuidString:)) else { return nil }

        // Finder may still have the previous extension process while PawShot updates.
        let pathKey = host == "new-markdown" ? "folder" : "item"
        let paths = items.dropFirst().compactMap { item -> FinderRelativePath? in
            guard item.name == pathKey, let value = item.value else { return nil }
            return FinderRelativePath(relativeString: value)
        }
        guard paths.count == items.count - 1 else { return nil }
        self.init(scopeID: id, action: action, paths: paths)
    }

    var url: URL? {
        var route = URLComponents()
        route.scheme = Self.scheme
        route.host = action.route
        route.queryItems = [URLQueryItem(name: "scope", value: scopeID.uuidString)] +
            paths.map { URLQueryItem(name: "item", value: $0.relativeString) }
        guard let url = route.url, url.absoluteString.utf8.count <= 524_288 else { return nil }
        return url
    }
}

enum FinderMenuDepth: Int, CaseIterable, Codable {
    case one = 1
    case two = 2

    var title: String { self == .one ? "一层" : "两层" }
}

struct FinderMenuFavorite: Codable, Equatable {
    let id: UUID
    let title: String
    let symbol: String
}

/// An app the Finder menu offers to open the selection with. PawShot renders
/// the icon, so the sandboxed extension never reads other app bundles.
struct FinderMenuApp: Codable, Equatable {
    let id: UUID
    let title: String
    /// A 16 pt PNG at 2x.
    let icon: Data?
}

// Keep the existing preference domain so installed extensions retain the selected folder.
struct FinderMenuSettings: Codable {
    static let domain = "dev.shiguang.screenshot.finder-menu"
    static let didChange = Notification.Name("\(domain).did-change")
    private static let key = "settings"

    let scope: FinderScope?
    let language: AppLanguage
    let depth: FinderMenuDepth
    let favorites: [FinderMenuFavorite]
    let apps: [FinderMenuApp]

    init(scope: FinderScope?, language: AppLanguage, depth: FinderMenuDepth, favorites: [FinderMenuFavorite],
         apps: [FinderMenuApp] = []) {
        self.scope = scope
        self.language = language
        self.depth = depth
        self.favorites = favorites
        self.apps = apps
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        scope = try values.decodeIfPresent(FinderScope.self, forKey: .scope)
        language = try values.decode(AppLanguage.self, forKey: .language)
        let storedDepth = try values.decodeIfPresent(Int.self, forKey: .depth)
        depth = storedDepth.flatMap(FinderMenuDepth.init(rawValue:)) ?? .two
        favorites = try values.decodeIfPresent([FinderMenuFavorite].self, forKey: .favorites) ?? []
        apps = try values.decodeIfPresent([FinderMenuApp].self, forKey: .apps) ?? []
    }

    static func load() -> Self? {
        guard let data = UserDefaults(suiteName: domain)?.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(Self.self, from: data)
    }

    func publish() {
        guard let defaults = UserDefaults(suiteName: Self.domain),
              let data = try? PropertyListEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
        defaults.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            Self.didChange, object: nil, userInfo: nil, deliverImmediately: true
        )
    }
}
