import CryptoKit
import Darwin
import Foundation

enum FinderFileError: LocalizedError, Equatable {
    case invalidName, alreadyExists, unsupportedFolder, unavailableFolder, permissionDenied, diskFull
    case changedSelection, invalidDestination, differentVolumes
    case destinationConflict(String)
    case io(Int32)

    var errorDescription: String? {
        switch self {
        case .invalidName: return L("请输入有效的文件名，文件名不能以点开头或包含路径符号。")
        case .alreadyExists: return L("同名文件已存在，请换一个名称。")
        case .unsupportedFolder: return L("请选择一个本地文件夹。")
        case .unavailableFolder: return L("目标文件夹已移动或访问范围已更改，请重新选择。")
        case .permissionDenied: return L("无法访问此位置，请检查文件权限和完整磁盘访问设置。")
        case .diskFull: return L("存储空间不足，无法完成文件操作。")
        case .changedSelection: return L("所选项目已移动或被替换，请在访达中重新选择。")
        case .invalidDestination: return L("不能将文件夹放入它自身或它的子文件夹。")
        case .differentVolumes: return L("移动仅支持同一磁盘。请使用「复制到…」。")
        case .destinationConflict(let name): return String(format: L("目标文件夹已存在「%@」。"), name)
        case .io(let code): return NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription
        }
    }

    init(errno: Int32) {
        switch errno {
        case EEXIST: self = .alreadyExists
        case ENAMETOOLONG: self = .invalidName
        case ENOENT, ENOTDIR, ELOOP: self = .unavailableFolder
        case EACCES, EPERM, EROFS: self = .permissionDenied
        case ENOSPC, EDQUOT: self = .diskFull
        default: self = .io(errno)
        }
    }
}

struct FinderItemIdentity: Codable, Equatable, Sendable {
    let inode: UInt64
    let birthSecond: Int64
    let birthNanosecond: Int64

    init(descriptor: Int32) throws {
        var details = stat()
        guard fstat(descriptor, &details) == 0 else { throw FinderFileError(errno: errno) }
        self.init(details)
    }

    init(_ details: stat) {
        inode = details.st_ino
        birthSecond = Int64(details.st_birthtimespec.tv_sec)
        birthNanosecond = Int64(details.st_birthtimespec.tv_nsec)
    }
}

struct FinderFolderGrant: Codable, Sendable {
    let scope: FinderScope
    let identity: FinderItemIdentity
    let volumeID: String?
}

struct FinderDestination {
    let scopeID: UUID
    let path: FinderRelativePath
    let url: URL
    let identity: FinderItemIdentity
}

struct FinderSelectedItem: Equatable, Sendable {
    let path: FinderRelativePath
    let url: URL
    let identity: FinderItemIdentity
    let isDirectory: Bool
    let deviceID: dev_t
}

struct FinderTransferFailure: LocalizedError {
    let completed: [URL]
    let item: String
    let reason: Error

    var errorDescription: String? {
        String(format: L("处理「%@」时停止，已完成 %ld 项。"), item, completed.count) +
            "\n" + reason.localizedDescription
    }
}

enum FinderArchiveError: LocalizedError, Equatable {
    case differentFolders, unsupported, compressFailed, extractFailed, unsafeContents

    var errorDescription: String? {
        switch self {
        case .differentFolders: return L("请选择同一个文件夹中的项目进行压缩。")
        case .unsupported: return L("请选择支持解压的压缩文件。")
        case .compressFailed: return L("无法创建压缩包，请检查文件权限和可用空间。")
        case .extractFailed: return L("无法解压。请检查压缩包是否完整、是否需要密码，以及可用空间。")
        case .unsafeContents: return L("压缩包包含指向目标目录之外的链接或不支持的项目。")
        }
    }
}

enum FinderFiles {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    static func grant(for selectedFolder: URL, localVolumeOnly: Bool = true) throws -> FinderFolderGrant {
        guard selectedFolder.isFileURL else { throw FinderFileError.unsupportedFolder }
        let folder = selectedFolder.resolvingSymlinksInPath().standardizedFileURL
        let volumeID = localVolumeOnly ? try localVolumeID(for: folder) : nil
        return try makeGrant(scope: FinderScope(id: UUID(), directory: folder), volumeID: volumeID, requiresWrite: true)
    }

    static func allFoldersGrant(id: UUID) throws -> FinderFolderGrant {
        try makeGrant(scope: .allFolders(id: id), volumeID: nil, requiresWrite: false)
    }

    private static func makeGrant(scope: FinderScope, volumeID: String?, requiresWrite: Bool) throws -> FinderFolderGrant {
        let descriptor = open(scope.directory.path, directoryFlags)
        guard descriptor >= 0 else { throw FinderFileError(errno: errno) }
        defer { close(descriptor) }
        if requiresWrite, faccessat(descriptor, ".", W_OK, AT_EACCESS) != 0 {
            throw FinderFileError(errno: errno)
        }
        return FinderFolderGrant(
            scope: scope,
            identity: try FinderItemIdentity(descriptor: descriptor),
            volumeID: volumeID
        )
    }

    static func destination(at path: FinderRelativePath, in grant: FinderFolderGrant) throws -> FinderDestination {
        try withDirectory(at: path, in: grant) { descriptor, folder in
            FinderDestination(scopeID: grant.scope.id, path: path, url: folder,
                              identity: try FinderItemIdentity(descriptor: descriptor))
        }
    }

    static func create(named input: String, format: FinderFileFormat, at destination: FinderDestination,
                       in grant: FinderFolderGrant) throws -> URL {
        guard destination.scopeID == grant.scope.id else { throw FinderFileError.unavailableFolder }
        let name = try filename(for: input, format: format)
        return try withDirectory(at: destination.path, in: grant) { descriptor, folder in
            guard try FinderItemIdentity(descriptor: descriptor) == destination.identity else {
                throw FinderFileError.unavailableFolder
            }
            let contents = try initialContents(for: format)
            if contents.isEmpty {
                close(try createExclusiveFile(in: descriptor, name: name))
            } else {
                let temporaryName = ".pawshot-\(UUID().uuidString).tmp"
                let file = try createExclusiveFile(in: descriptor, name: temporaryName)
                defer {
                    close(file)
                    unlinkat(descriptor, temporaryName, 0)
                }
                try write(contents, to: file)
                try renameExclusive(temporaryName, in: descriptor, to: name, in: descriptor)
            }
            return folder.appendingPathComponent(name, isDirectory: false)
        }
    }

    static func customFilename(name: String, extension rawExtension: String) throws -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedExt = rawExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let combined: String
        if trimmedName.isEmpty {
            guard !cleanedExt.isEmpty else { throw FinderFileError.invalidName }
            combined = "." + cleanedExt
        } else if cleanedExt.isEmpty {
            combined = trimmedName
        } else if trimmedName.lowercased().hasSuffix("." + cleanedExt.lowercased()) {
            combined = trimmedName
        } else {
            combined = "\(trimmedName).\(cleanedExt)"
        }
        guard !combined.isEmpty,
              combined != ".",
              combined != "..",
              !combined.contains("/"),
              !combined.contains(":"),
              !combined.utf8.contains(0),
              combined.utf8.count <= 255 else {
            throw FinderFileError.invalidName
        }
        return combined
    }

    static func createCustom(named name: String, extension rawExtension: String,
                             at destination: FinderDestination,
                             in grant: FinderFolderGrant) throws -> URL {
        guard destination.scopeID == grant.scope.id else { throw FinderFileError.unavailableFolder }
        let finalName = try customFilename(name: name, extension: rawExtension)
        return try withDirectory(at: destination.path, in: grant) { descriptor, folder in
            guard try FinderItemIdentity(descriptor: descriptor) == destination.identity else {
                throw FinderFileError.unavailableFolder
            }
            close(try createExclusiveFile(in: descriptor, name: finalName))
            return folder.appendingPathComponent(finalName, isDirectory: false)
        }
    }

    private static func initialContents(for format: FinderFileFormat) throws -> Data {
        switch format {
        case .docx:
            return try makeOOXMLArchive(entries: [
                ("[Content_Types].xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"),
                ("_rels/.rels",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
                ("word/document.xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p/></w:body></w:document>")
            ])
        case .xlsx:
            return try makeOOXMLArchive(entries: [
                ("[Content_Types].xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"),
                ("_rels/.rels",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
                ("xl/workbook.xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
                ("xl/_rels/workbook.xml.rels",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"),
                ("xl/worksheets/sheet1.xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>")
            ])
        case .pptx:
            return try makeOOXMLArchive(entries: [
                ("[Content_Types].xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/><Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/></Types>"),
                ("_rels/.rels",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"),
                ("ppt/presentation.xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:presentation xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId1\"/></p:sldIdLst><p:sldSz cx=\"9144000\" cy=\"6858000\" type=\"screen4x3\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>"),
                ("ppt/_rels/presentation.xml.rels",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/></Relationships>"),
                ("ppt/slides/slide1.xml",
                 "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:sld xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sld>")
            ])
        default:
            return format.initialContents
        }
    }

    private static func makeOOXMLArchive(entries: [(String, String)]) throws -> Data {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("pawshot-ooxml-\(UUID().uuidString)", isDirectory: true)
        let contentDir = staging.appendingPathComponent("content", isDirectory: true)
        let outputURL = staging.appendingPathComponent("template.zip")
        try fm.createDirectory(at: contentDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var relativePaths: [String] = []
        for (path, xml) in entries {
            let fileURL = contentDir.appendingPathComponent(path)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(xml.utf8).write(to: fileURL)
            relativePaths.append(path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-c", "--format", "zip", "-f", outputURL.path, "-C", contentDir.path] + relativePaths
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FinderFileError.io(EIO)
        }
        return try Data(contentsOf: outputURL)
    }

    /// Permanently deletes verified items without moving them to Trash.
    static func permanentlyDelete(items: [FinderSelectedItem], in grant: FinderFolderGrant) throws {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).resolvingSymlinksInPath().standardizedFileURL.path
        let protectedPaths: Set<String> = [
            "/", "/System", "/Applications", "/Library", "/Users", "/Volumes", "/private", home
        ]
        var completed: [URL] = []
        for item in items {
            do {
                guard let parent = item.path.parent, let name = item.path.name else {
                    throw FinderFileError.permissionDenied
                }
                let resolvedPath = item.url.resolvingSymlinksInPath().standardizedFileURL.path
                if protectedPaths.contains(resolvedPath) {
                    throw FinderFileError.permissionDenied
                }
                try withDirectory(at: parent, in: grant) { descriptor, folder in
                    let current = try itemDetails(name, in: descriptor)
                    guard FinderItemIdentity(current) == item.identity else {
                        throw FinderFileError.changedSelection
                    }
                    let isDir = (current.st_mode & S_IFMT) == S_IFDIR
                    if isDir {
                        let targetURL = folder.appendingPathComponent(name, isDirectory: true)
                        try FileManager.default.removeItem(at: targetURL)
                    } else {
                        guard unlinkat(descriptor, name, 0) == 0 else {
                            throw FinderFileError(errno: errno)
                        }
                    }
                }
                completed.append(item.url)
            } catch {
                guard !completed.isEmpty else { throw error }
                throw FinderTransferFailure(completed: completed, item: item.url.lastPathComponent, reason: error)
            }
        }
    }

    static func filename(for input: String, format: FinderFileFormat) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw FinderFileError.invalidName
        }
        let suffix = "." + format.rawValue
        return name.lowercased().hasSuffix(suffix) ? name : name + suffix
    }

    static func item(at path: FinderRelativePath, in grant: FinderFolderGrant) throws -> FinderSelectedItem {
        guard let parent = path.parent, let name = path.name else {
            return try withDirectory(at: .root, in: grant) { descriptor, folder in
                let info = try descriptorStat(descriptor)
                return FinderSelectedItem(path: .root, url: folder, identity: FinderItemIdentity(info),
                                          isDirectory: true, deviceID: info.st_dev)
            }
        }
        return try withDirectory(at: parent, in: grant) { descriptor, folder in
            let details = try itemDetails(name, in: descriptor)
            let directory = details.st_mode & S_IFMT == S_IFDIR
            return FinderSelectedItem(path: path, url: folder.appendingPathComponent(name, isDirectory: directory),
                                      identity: FinderItemIdentity(details), isDirectory: directory,
                                      deviceID: details.st_dev)
        }
    }

    static func terminalFolder(for item: FinderSelectedItem, in grant: FinderFolderGrant) throws -> URL {
        let path = item.isDirectory ? item.path : (item.path.parent ?? .root)
        return try destination(at: path, in: grant).url
    }

    static func transfer(_ operation: FinderTransfer, items: [FinderSelectedItem],
                         from sourceGrant: FinderFolderGrant, to targetGrant: FinderFolderGrant) throws -> [URL] {
        return try withDirectory(at: .root, in: targetGrant) { target, targetURL in
            let targetDevice = try descriptorStat(target).st_dev
            let caseSensitive = try targetURL.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames ?? false
            var names: Set<String> = []
            let paths = Set(items.map(\.path))
            for item in items {
                guard let name = item.path.name else { throw FinderFileError.changedSelection }
                var ancestor = item.path.parent
                while let parent = ancestor {
                    guard !paths.contains(parent) else { throw FinderFileError.changedSelection }
                    ancestor = parent.parent
                }
                if item.isDirectory, targetURL.pathComponents.starts(with: item.url.pathComponents) {
                    throw FinderFileError.invalidDestination
                }
                let key = caseSensitive ? name : name.lowercased()
                guard names.insert(key).inserted else { throw FinderFileError.destinationConflict(name) }
                var details = stat()
                guard fstatat(target, name, &details, AT_SYMLINK_NOFOLLOW) != 0 else {
                    throw FinderFileError.destinationConflict(name)
                }
                guard errno == ENOENT else { throw FinderFileError(errno: errno) }
                let current = try self.item(at: item.path, in: sourceGrant)
                guard current.identity == item.identity, current.deviceID == item.deviceID else {
                    throw FinderFileError.changedSelection
                }
                if operation == .move, current.deviceID != targetDevice { throw FinderFileError.differentVolumes }
            }

            var completed: [URL] = []
            for item in items {
                guard let parent = item.path.parent, let name = item.path.name else {
                    throw FinderFileError.changedSelection
                }
                do {
                    try withDirectory(at: parent, in: sourceGrant) { source, sourceURL in
                        try validateItem(name, in: source, expected: item.identity)
                        guard try directoryURL(for: target).path == targetURL.path else {
                            throw FinderFileError.unavailableFolder
                        }
                        if operation == .move {
                            try renameExclusive(name, in: source, to: name, in: target)
                        } else {
                            try copyItem(name, from: source, sourceURL: sourceURL, expected: item.identity,
                                         to: target, targetURL: targetURL)
                        }
                    }
                    completed.append(targetURL.appendingPathComponent(name, isDirectory: item.isDirectory))
                } catch {
                    throw FinderTransferFailure(completed: completed, item: name, reason: error)
                }
            }
            return completed
        }
    }

    private static func copyItem(_ name: String, from source: Int32, sourceURL: URL,
                                 expected: FinderItemIdentity, to target: Int32, targetURL: URL) throws {
        try withStagingDirectory(in: target) { staging, stagingURL in
            let stagedItem = stagingURL.appendingPathComponent(name)
            guard try directoryURL(for: source).path == sourceURL.path else { throw FinderFileError.unavailableFolder }
            try FileManager.default.copyItem(at: sourceURL.appendingPathComponent(name), to: stagedItem)
            try validateItem(name, in: source, expected: expected)
            guard try directoryURL(for: target).path == targetURL.path else { throw FinderFileError.unavailableFolder }
            try renameExclusive(name, in: staging, to: name, in: target)
        }
    }

    private static func withStagingDirectory<Result>(in target: Int32,
                                                     _ operation: (Int32, URL) throws -> Result) throws -> Result {
        let stagingName = ".pawshot-work-\(UUID().uuidString)"
        guard mkdirat(target, stagingName, 0o700) == 0 else { throw FinderFileError(errno: errno) }
        let staging = openat(target, stagingName, directoryFlags)
        guard staging >= 0 else {
            let error = FinderFileError(errno: errno)
            unlinkat(target, stagingName, AT_REMOVEDIR)
            throw error
        }
        defer {
            if let folder = try? directoryURL(for: staging), folder.lastPathComponent == stagingName {
                try? FileManager.default.removeItem(at: folder)
            }
            close(staging)
        }
        return try operation(staging, directoryURL(for: staging))
    }

    private static func itemDetails(_ name: String, in directory: Int32) throws -> stat {
        var details = stat()
        guard fstatat(directory, name, &details, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw FinderFileError(errno: errno)
        }
        return details
    }

    private static func descriptorStat(_ descriptor: Int32) throws -> stat {
        var details = stat()
        guard fstat(descriptor, &details) == 0 else { throw FinderFileError(errno: errno) }
        return details
    }

    private static func validateItem(_ name: String, in directory: Int32,
                                     expected: FinderItemIdentity) throws {
        guard try FinderItemIdentity(itemDetails(name, in: directory)) == expected else {
            throw FinderFileError.changedSelection
        }
    }

    private static func createExclusiveFile(in directory: Int32, name: String) throws -> Int32 {
        let descriptor = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else { throw FinderFileError(errno: errno) }
        return descriptor
    }

    private static func write(_ data: Data, to file: Int32) throws {
        try data.withUnsafeBytes { buffer in
            guard let start = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(file, start.advanced(by: offset), buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw FinderFileError(errno: count == 0 ? EIO : errno) }
                offset += count
            }
        }
    }

    private static func renameExclusive(_ from: String, in source: Int32,
                                        to name: String, in target: Int32) throws {
        guard renameatx_np(source, from, target, name, UInt32(RENAME_EXCL)) == 0 else {
            throw FinderFileError(errno: errno)
        }
    }

    private static func localVolumeID(for directory: URL) throws -> String {
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeURLKey, .volumeUUIDStringKey, .isUbiquitousItemKey]
        let values = try directory.resourceValues(forKeys: keys)
        let homeLibrary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let cloudFolders = ["CloudStorage", "Mobile Documents"].map {
            homeLibrary.appendingPathComponent($0).pathComponents
        }
        guard values.volumeIsLocal == true, let volumeID = values.volumeUUIDString,
              directory.path != values.volume?.standardizedFileURL.path,
              values.isUbiquitousItem != true,
              !cloudFolders.contains(where: { directory.pathComponents.starts(with: $0) }) else {
            throw FinderFileError.unsupportedFolder
        }
        return volumeID
    }

    private static func directoryURL(for descriptor: Int32) throws -> URL {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) == 0 else { throw FinderFileError(errno: errno) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true).standardizedFileURL
    }

    private static func withDirectory<T>(
        at path: FinderRelativePath, in grant: FinderFolderGrant,
        _ action: (Int32, URL) throws -> T
    ) throws -> T {
        let root = grant.scope.directory
        let components: [String]
        if grant.scope.coversAllFolders {
            let requested = root.appendingPathComponent(path.relativeString, isDirectory: true)
            // Foundation may shorten /private/var to /var. Walk the physical path so openat can reject new links.
            guard let resolved = realpath(requested.path, nil) else { throw FinderFileError(errno: errno) }
            defer { free(resolved) }
            components = String(cString: resolved).split(separator: "/").map(String.init)
        } else {
            components = path.components
        }
        var descriptor = open(root.path, directoryFlags)
        guard descriptor >= 0 else { throw FinderFileError(errno: errno) }
        defer { close(descriptor) }
        guard try FinderItemIdentity(descriptor: descriptor) == grant.identity else {
            throw FinderFileError.unavailableFolder
        }
        var folder = root
        // Walk the authorized path without following links introduced after resolving it.
        for component in components {
            let next = openat(descriptor, component, directoryFlags)
            guard next >= 0 else { throw FinderFileError(errno: errno) }
            close(descriptor)
            descriptor = next
            folder.appendPathComponent(component, isDirectory: true)
        }
        folder = folder.standardizedFileURL
        if let volumeID = grant.volumeID, try localVolumeID(for: folder) != volumeID {
            throw FinderFileError.unsupportedFolder
        }
        guard try directoryURL(for: descriptor).path == folder.path else {
            throw FinderFileError.unavailableFolder
        }
        return try action(descriptor, folder)
    }
}

extension FinderFiles {
    private static let quarantineAttribute = "com.apple.quarantine"

    static func archive(_ operation: FinderArchiveOperation, items: [FinderSelectedItem], in grant: FinderFolderGrant) throws -> [URL] {
        if case .compress(let format) = operation {
            return [try compress(items, format: format, in: grant)]
        }

        var completed: [URL] = []
        for item in items {
            do {
                completed.append(try extract(item, in: grant))
            } catch {
                guard !completed.isEmpty else { throw error }
                throw FinderTransferFailure(completed: completed, item: item.url.lastPathComponent, reason: error)
            }
        }
        return completed
    }

    private static func compress(_ items: [FinderSelectedItem], format: FinderArchiveFormat,
                                 in grant: FinderFolderGrant) throws -> URL {
        guard let parent = items.first?.path.parent, items.allSatisfy({ $0.path.parent == parent }) else {
            throw FinderArchiveError.differentFolders
        }
        let names = items.compactMap(\.path.name)
        let archiveName = items.count == 1 ? names[0] : L("归档")
        return try withDirectory(at: parent, in: grant) { directory, folder in
            let verifySources = {
                for (name, item) in zip(names, items) {
                    try validateItem(name, in: directory, expected: item.identity)
                }
            }
            try verifySources()
            return try withStagingDirectory(in: directory) { staging, stagingURL in
                let filename = format.stagingFilename
                let output = stagingURL.appendingPathComponent(filename)
                // Prefix operands to avoid interpreting Finder names as bsdtar options or @archive inputs.
                let sources = names.map { "./" + $0 }
                try runArchiveTool(format.tarArguments + ["--one-file-system", "-f", output.path, "--"] + sources,
                                   in: folder, failure: .compressFailed)
                try verifySources()
                try verifyDirectory(directory, at: folder)
                return try publishArchiveItem(filename, from: staging, to: directory, at: folder,
                                              base: archiveName, suffix: format.fileExtension)
            }
        }
    }

    private static func extract(_ item: FinderSelectedItem, in grant: FinderFolderGrant) throws -> URL {
        guard let parent = item.path.parent, let name = item.path.name,
              let suffix = FinderArchiveOperation.suffix(for: name) else { throw FinderArchiveError.unsupported }
        let base = String(name.dropLast(suffix.count))
        return try withDirectory(at: parent, in: grant) { directory, folder in
            let input = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard input >= 0 else { throw FinderFileError(errno: errno) }
            let handle = FileHandle(fileDescriptor: input, closeOnDealloc: true)
            var details = stat()
            guard fstat(input, &details) == 0 else { throw FinderFileError(errno: errno) }
            guard details.st_mode & S_IFMT == S_IFREG else { throw FinderArchiveError.unsupported }
            guard FinderItemIdentity(details) == item.identity else { throw FinderFileError.changedSelection }
            let quarantine = try readQuarantine(input)
            return try withStagingDirectory(in: directory) { staging, stagingURL in
                let outputName = "expanded"
                guard mkdirat(staging, outputName, 0o755) == 0 else { throw FinderFileError(errno: errno) }
                let output = stagingURL.appendingPathComponent(outputName, isDirectory: true)
                // Keep bsdtar's path and symlink protections enabled. Publish only after a successful extraction.
                try runArchiveTool(["-x", "--no-same-permissions", "--no-same-owner", "--no-mac-metadata",
                                    "--safe-writes", "-f", "-"], in: output, input: handle, failure: .extractFailed)
                try checkExtractedContents(output, preserving: quarantine)
                try validateItem(name, in: directory, expected: item.identity)
                try verifyDirectory(directory, at: folder)
                return try publishArchiveItem(outputName, from: staging, to: directory, at: folder,
                                              base: base, suffix: "")
            }
        }
    }

    private static func runArchiveTool(_ arguments: [String], in folder: URL, input: FileHandle? = nil,
                                       failure: FinderArchiveError) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        process.standardInput = input ?? FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw failure }
    }

    private static func verifyDirectory(_ directory: Int32, at folder: URL) throws {
        guard try directoryURL(for: directory).path == folder.path else { throw FinderFileError.unavailableFolder }
    }

    private static func publishArchiveItem(_ item: String, from staging: Int32, to directory: Int32,
                                           at folder: URL, base: String, suffix: String) throws -> URL {
        var sequence = 1
        while true {
            let ending = (sequence == 1 ? "" : " \(sequence)") + suffix
            var stem = base == "." || base == ".." ? L("归档") : base
            while stem.utf8.count + ending.utf8.count > Int(NAME_MAX) { stem.removeLast() }
            let name = (stem.isEmpty ? L("归档") : stem) + ending
            do {
                try renameExclusive(item, in: staging, to: name, in: directory)
                return folder.appendingPathComponent(name, isDirectory: suffix.isEmpty)
            } catch FinderFileError.alreadyExists {
                sequence += 1
            }
        }
    }

    private static func checkExtractedContents(_ directory: URL, preserving quarantine: Data?) throws {
        var listingError: Error?
        guard let files = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [], errorHandler: { _, error in
                listingError = error
                return false
            }
        ) else { throw FinderArchiveError.extractFailed }
        let root = directory.standardizedFileURL.pathComponents
        try writeQuarantine(quarantine, to: directory)
        for case let file as URL in files {
            var details = stat()
            guard lstat(file.path, &details) == 0 else { throw FinderFileError(errno: errno) }
            switch details.st_mode & S_IFMT {
            case S_IFREG, S_IFDIR:
                try writeQuarantine(quarantine, to: file)
            case S_IFLNK:
                files.skipDescendants()
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: file.path)
                let components = file.deletingLastPathComponent().appendingPathComponent(target).standardizedFileURL.pathComponents
                guard !target.hasPrefix("/"), components.starts(with: root) else {
                    throw FinderArchiveError.unsafeContents
                }
            default:
                throw FinderArchiveError.unsafeContents
            }
        }
        if let listingError { throw listingError }
    }

    private static func readQuarantine(_ file: Int32) throws -> Data? {
        let size = fgetxattr(file, quarantineAttribute, nil, 0, 0, 0)
        if size < 0, errno == ENOATTR || errno == ENOTSUP { return nil }
        guard size >= 0 else { throw FinderFileError(errno: errno) }
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let copied = data.withUnsafeMutableBytes {
            fgetxattr(file, quarantineAttribute, $0.baseAddress, $0.count, 0, 0)
        }
        guard copied >= 0 else { throw FinderFileError(errno: errno) }
        data.count = copied
        return data
    }

    private static func writeQuarantine(_ quarantine: Data?, to file: URL) throws {
        guard let quarantine else { return }
        let result = quarantine.withUnsafeBytes {
            setxattr(file.path, quarantineAttribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        guard result == 0 else { throw FinderFileError(errno: errno) }
    }

    // MARK: - Extended Finder Actions

    private static var protectedSystemPaths: Set<String> {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL.path
        return ["/", "/System", "/Applications", "/Library", "/Users", "/Volumes", "/private", home]
    }

    /// Creates native macOS Finder aliases (falling back to symlinks) on Desktop.
    static func sendShortcutsToDesktop(
        items: [FinderSelectedItem],
        in grant: FinderFolderGrant,
        desktopURL explicitDesktop: URL? = nil
    ) throws -> [URL] {
        guard let desktop = explicitDesktop ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else {
            throw FinderFileError.unavailableFolder
        }
        let fm = FileManager.default
        var created: [URL] = []
        for item in items {
            let verified = try self.item(at: item.path, in: grant)
            guard verified.identity == item.identity else {
                throw FinderFileError.changedSelection
            }
            let baseName = verified.url.lastPathComponent
            let candidateURL = uniqueAliasURL(baseName: baseName, in: desktop, fileManager: fm)
            do {
                let bookmark = try verified.url.bookmarkData(
                    options: .suitableForBookmarkFile,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                try URL.writeBookmarkData(bookmark, to: candidateURL)
            } catch {
                try fm.createSymbolicLink(at: candidateURL, withDestinationURL: verified.url)
            }
            created.append(candidateURL)
        }
        return created
    }

    private static func uniqueAliasURL(baseName: String, in directory: URL, fileManager: FileManager) -> URL {
        let aliasSuffix = L("替身")
        let first = directory.appendingPathComponent("\(baseName) \(aliasSuffix)")
        if !fileManager.fileExists(atPath: first.path) { return first }
        for index in 2...999 {
            let candidate = directory.appendingPathComponent("\(baseName) \(aliasSuffix) \(index)")
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
        }
        return directory.appendingPathComponent("\(baseName) \(UUID().uuidString.prefix(6))")
    }

    /// Creates a folder named after the first selected file's stem (without extension)
    /// in the same directory and moves all selected items into it.
    static func newFolderFromName(items: [FinderSelectedItem], in grant: FinderFolderGrant) throws -> URL {
        guard let first = items.first, let parentPath = first.path.parent else {
            throw FinderFileError.changedSelection
        }
        guard items.allSatisfy({ $0.path.parent == parentPath }) else {
            throw FinderFileError.invalidDestination
        }
        let parentDir = try destination(at: parentPath, in: grant)
        let rawName = first.url.lastPathComponent
        let baseStem: String
        if first.isDirectory {
            baseStem = "\(rawName) \(L("文件夹"))"
        } else if let archiveSuffix = FinderArchiveOperation.suffix(for: rawName) {
            baseStem = String(rawName.dropLast(archiveSuffix.count))
        } else {
            let stem = first.url.deletingPathExtension().lastPathComponent
            baseStem = (stem.isEmpty || stem == rawName) ? "\(rawName) \(L("文件夹"))" : stem
        }

        let fm = FileManager.default
        let selectedNames = Set(items.map { $0.url.lastPathComponent.lowercased() })
        var folderName = baseStem
        if fm.fileExists(atPath: parentDir.url.appendingPathComponent(folderName).path)
            || selectedNames.contains(folderName.lowercased()) {
            var resolved = "\(baseStem) 2"
            for i in 2...999 {
                let candidate = "\(baseStem) \(i)"
                if !fm.fileExists(atPath: parentDir.url.appendingPathComponent(candidate).path)
                    && !selectedNames.contains(candidate.lowercased()) {
                    resolved = candidate
                    break
                }
            }
            folderName = resolved
        }

        let folderURL = parentDir.url.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: false)

        let targetGrant = try Self.grant(for: folderURL, localVolumeOnly: !grant.scope.coversAllFolders)
        do {
            _ = try transfer(.move, items: items, from: grant, to: targetGrant)
        } catch {
            if (try? fm.contentsOfDirectory(atPath: folderURL.path).isEmpty) == true {
                try? fm.removeItem(at: folderURL)
            }
            throw error
        }
        return folderURL
    }

    /// Grants user read/write (and execute for directories) permissions and clears `UF_IMMUTABLE`.
    static func grantWritePermission(items: [FinderSelectedItem], in grant: FinderFolderGrant) throws -> Int {
        var updatedCount = 0
        let protected = protectedSystemPaths
        for item in items {
            let verified = try self.item(at: item.path, in: grant)
            guard verified.identity == item.identity else {
                throw FinderFileError.changedSelection
            }
            let resolvedPath = verified.url.resolvingSymlinksInPath().standardizedFileURL.path
            if protected.contains(resolvedPath) {
                throw FinderFileError.permissionDenied
            }
            try makeWritable(at: verified.url)
            updatedCount += 1

            if verified.isDirectory {
                let fm = FileManager.default
                if let enumerator = fm.enumerator(
                    at: verified.url,
                    includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                    options: []
                ) {
                    var visited = 0
                    for case let child as URL in enumerator {
                        visited += 1
                        if visited > 5_000 { break }
                        let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey])
                        if values?.isSymbolicLink == true { continue }
                        try? makeWritable(at: child)
                        updatedCount += 1
                    }
                }
            }
        }
        return updatedCount
    }

    private static func makeWritable(at url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw FinderFileError(errno: errno) }
        if (info.st_flags & UInt32(UF_IMMUTABLE)) != 0 {
            _ = chflags(url.path, info.st_flags & ~UInt32(UF_IMMUTABLE))
        }
        let isDir = (info.st_mode & S_IFMT) == S_IFDIR
        let desiredBits: mode_t = isDir ? (S_IRUSR | S_IWUSR | S_IXUSR) : (S_IRUSR | S_IWUSR)
        let nextMode = (info.st_mode & 0o7777) | desiredBits
        if nextMode != (info.st_mode & 0o7777) {
            guard chmod(url.path, nextMode) == 0 else {
                throw FinderFileError(errno: errno)
            }
        }
    }

    /// Sets or clears the per-item macOS hidden flag (`UF_HIDDEN`).
    static func setItemsHidden(_ hidden: Bool, items: [FinderSelectedItem], in grant: FinderFolderGrant) throws -> [URL] {
        var updated: [URL] = []
        for item in items {
            let verified = try self.item(at: item.path, in: grant)
            guard verified.identity == item.identity else {
                throw FinderFileError.changedSelection
            }
            var targetURL = verified.url
            var values = URLResourceValues()
            values.isHidden = hidden
            try targetURL.setResourceValues(values)
            updated.append(targetURL)
        }
        return updated
    }

    /// Toggles `hasHiddenExtension` across selected items (flips to the opposite of the first item's state).
    static func toggleExtensionsHidden(items: [FinderSelectedItem], in grant: FinderFolderGrant) throws -> (hidden: Bool, count: Int) {
        var verifiedURLs: [URL] = []
        for item in items {
            let verified = try self.item(at: item.path, in: grant)
            guard verified.identity == item.identity else {
                throw FinderFileError.changedSelection
            }
            if !verified.isDirectory {
                verifiedURLs.append(verified.url)
            }
        }
        guard !verifiedURLs.isEmpty else { return (false, 0) }
        let currentlyHidden = (try? verifiedURLs[0].resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension) ?? false
        let nextHidden = !currentlyHidden
        for var url in verifiedURLs {
            var values = URLResourceValues()
            values.hasHiddenExtension = nextHidden
            try url.setResourceValues(values)
        }
        return (nextHidden, verifiedURLs.count)
    }

    // MARK: - Garbled Filename Detection & Repair

    struct GarbledNameSuggestion: Identifiable, Equatable, Sendable {
        let item: FinderSelectedItem
        let originalName: String
        let suggestedName: String
        let encodingLabel: String

        var id: String { item.url.path }
    }

    static func suggestGarbledNameFix(for rawName: String) -> (fixed: String, encoding: String)? {
        guard !rawName.isEmpty, !rawName.allSatisfy(\.isASCII) else { return nil }
        // Already clean CJK without suspicious Latin-1/MacRoman mojibake characters.
        if containsCJK(rawName) && !containsMojibakeHint(rawName) {
            return nil
        }

        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)
        ))

        let sourceEncodings: [String.Encoding] = [.isoLatin1, .windowsCP1252, .macOSRoman]
        let targetEncodings: [(String.Encoding, String)] = [
            (.utf8, "UTF-8"),
            (gb18030, "GB18030 / GBK"),
            (.shiftJIS, "Shift-JIS"),
            (big5, "Big5")
        ]

        for source in sourceEncodings {
            guard let bytes = rawName.data(using: source, allowLossyConversion: false) else { continue }
            for (target, label) in targetEncodings {
                guard let decoded = String(data: bytes, encoding: target),
                      decoded != rawName,
                      isValidFilename(decoded),
                      containsCJK(decoded),
                      !decoded.contains("\u{FFFD}") else { continue }
                return (decoded, label)
            }
        }
        return nil
    }

    static func findGarbledNames(in items: [FinderSelectedItem], grant: FinderFolderGrant) throws -> [GarbledNameSuggestion] {
        var suggestions: [GarbledNameSuggestion] = []
        for item in items {
            let verified = try self.item(at: item.path, in: grant)
            guard verified.identity == item.identity else { continue }
            let original = verified.url.lastPathComponent
            if let (fixed, encoding) = suggestGarbledNameFix(for: original) {
                suggestions.append(GarbledNameSuggestion(
                    item: verified,
                    originalName: original,
                    suggestedName: fixed,
                    encodingLabel: encoding
                ))
            }
        }
        return suggestions
    }

    static func applyGarbledNameFixes(_ suggestions: [GarbledNameSuggestion], in grant: FinderFolderGrant) throws -> [URL] {
        var renamed: [URL] = []
        for suggestion in suggestions {
            guard let parentPath = suggestion.item.path.parent,
                  let originalName = suggestion.item.path.name else { continue }
            try withDirectory(at: parentPath, in: grant) { descriptor, folder in
                try validateItem(originalName, in: descriptor, expected: suggestion.item.identity)
                try renameExclusive(originalName, in: descriptor, to: suggestion.suggestedName, in: descriptor)
                renamed.append(folder.appendingPathComponent(suggestion.suggestedName, isDirectory: suggestion.item.isDirectory))
            }
        }
        return renamed
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
        }
    }

    private static func containsMojibakeHint(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x0080...0x00FF).contains(v)
        }
    }

    private static func isValidFilename(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains(":"),
              !name.utf8.contains(0), name.utf8.count <= 255 else {
            return false
        }
        return !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    // MARK: - File Info & Checksums

    struct FileInfoSnapshot: Sendable {
        let url: URL
        let name: String
        let path: String
        let isDirectory: Bool
        let kindDescription: String
        let totalBytes: UInt64
        let childCount: Int?
        let permissionsOctal: String
        let permissionsText: String
        let isWritable: Bool
        let isHidden: Bool
        let isExtensionHidden: Bool
        let createdAt: Date?
        let modifiedAt: Date?
        let md5Hex: String?
        let sha256Hex: String?
        let hashSkippedTooLarge: Bool
    }

    static func inspectFileInfo(item: FinderSelectedItem, in grant: FinderFolderGrant) throws -> FileInfoSnapshot {
        let verified = try self.item(at: item.path, in: grant)
        let url = verified.url
        let keys: Set<URLResourceKey> = [
            .localizedTypeDescriptionKey, .fileSizeKey, .creationDateKey,
            .contentModificationDateKey, .isHiddenKey, .hasHiddenExtensionKey, .isWritableKey
        ]
        let rv = try? url.resourceValues(forKeys: keys)
        var st = stat()
        _ = lstat(url.path, &st)
        let perms = st.st_mode & 0o777
        let octal = String(format: "%04o", perms)
        let permText = formatPOSIXPermissions(perms)

        var totalBytes: UInt64 = UInt64(max(0, rv?.fileSize ?? Int(st.st_size)))
        var childCount: Int?
        var md5Hex: String?
        var sha256Hex: String?
        var hashSkipped = false

        if verified.isDirectory {
            let (bytes, count) = directorySizeSummary(url: url, limit: 20_000)
            totalBytes = bytes
            childCount = count
        } else {
            let maxHashBytes: UInt64 = 256 * 1024 * 1024
            if totalBytes <= maxHashBytes {
                if let hashes = computeChecksums(at: url) {
                    md5Hex = hashes.md5
                    sha256Hex = hashes.sha256
                }
            } else {
                hashSkipped = true
            }
        }

        return FileInfoSnapshot(
            url: url,
            name: url.lastPathComponent,
            path: url.path,
            isDirectory: verified.isDirectory,
            kindDescription: rv?.localizedTypeDescription ?? (verified.isDirectory ? L("文件夹") : L("文稿")),
            totalBytes: totalBytes,
            childCount: childCount,
            permissionsOctal: octal,
            permissionsText: permText,
            isWritable: rv?.isWritable ?? (access(url.path, W_OK) == 0),
            isHidden: rv?.isHidden ?? false,
            isExtensionHidden: rv?.hasHiddenExtension ?? false,
            createdAt: rv?.creationDate,
            modifiedAt: rv?.contentModificationDate,
            md5Hex: md5Hex,
            sha256Hex: sha256Hex,
            hashSkippedTooLarge: hashSkipped
        )
    }

    private static func formatPOSIXPermissions(_ mode: mode_t) -> String {
        let bits: [(mode_t, Character)] = [
            (S_IRUSR, "r"), (S_IWUSR, "w"), (S_IXUSR, "x"),
            (S_IRGRP, "r"), (S_IWGRP, "w"), (S_IXGRP, "x"),
            (S_IROTH, "r"), (S_IWOTH, "w"), (S_IXOTH, "x")
        ]
        return String(bits.map { (mode & $0.0) != 0 ? $0.1 : "-" })
    }

    private static func directorySizeSummary(url: URL, limit: Int) -> (UInt64, Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return (0, 0) }
        var total: UInt64 = 0
        var count = 0
        for case let child as URL in enumerator {
            count += 1
            if count > limit { break }
            if let rv = try? child.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               rv.isRegularFile == true, let size = rv.fileSize {
                total += UInt64(max(0, size))
            }
        }
        return (total, count)
    }

    private static func computeChecksums(at url: URL) -> (md5: String, sha256: String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var sha = SHA256()
        var md5 = Insecure.MD5()
        while true {
            let chunk = autoreleasepool { () -> Data? in
                try? handle.read(upToCount: 512 * 1024)
            }
            guard let chunk, !chunk.isEmpty else { break }
            sha.update(data: chunk)
            md5.update(data: chunk)
        }
        let shaHex = sha.finalize().map { String(format: "%02x", $0) }.joined()
        let md5Hex = md5.finalize().map { String(format: "%02x", $0) }.joined()
        return (md5Hex, shaHex)
    }
}
