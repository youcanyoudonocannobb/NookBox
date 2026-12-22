import AppKit
import ImageIO
import UniformTypeIdentifiers

private struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw Failure(message: message) }
}

@MainActor
private final class Fixture {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NookBoxClipboardCheck-\(UUID())")
    let board = NSPasteboard(name: NSPasteboard.Name("NookBox.Check.\(UUID())"))
    let suite = "NookBox.ClipboardCheck.\(UUID())"
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var history = ClipboardHistory(directory: folder, pasteboard: board, preferences: defaults)
    func clean() {
        history.stop()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}

@main
@MainActor
struct ClipboardChecks {
    static func image() -> NSImage {
        let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 32, y: 0, width: 32, height: 32))
        return NSImage(cgImage: context.makeImage()!, size: CGSize(width: 64, height: 32))
    }

    static func richTextAndPersistence() async throws {
        let f = Fixture(); defer { f.clean() }
        let history = f.history
        let values = [NSPasteboard.PasteboardType.string.rawValue: Data("Clipboard fixture 中文".utf8),
                      NSPasteboard.PasteboardType.html.rawValue: Data("<b>Clipboard fixture 中文</b>".utf8)]
        let snapshot = ClipboardSnapshot(items: [values, ["local.nookbox.custom": Data([1, 2, 3, 4])]])
        try snapshot.write(to: f.board)
        history.poll()
        await history.waitForPendingCapture()
        try require(history.entries.count == 1 && history.entries[0].kind == .text, "Observe a system-style copy")
        let reopened = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults)
        f.board.clearContents(); f.board.setString("Replace current contents", forType: .string)
        try reopened.copy(reopened.entries[0])
        let restored = ClipboardSnapshot.read(f.board)!
        try require(restored.items == snapshot.items, "Restore every pasteboard item and representation after relaunch")
        reopened.captureCurrent()
        await reopened.waitForPendingCapture()
        try require(reopened.entries.count == 1, "Re-copy must not duplicate history")
    }

    static func imageCopyAndPreview() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyImage(image())
        let data = f.board.data(forType: .png)!
        let pixels = NSBitmapImageRep(data: data)!
        try require(pixels.pixelsWide == 64 && pixels.pixelsHigh == 32, "Copy image pixels at their original dimensions")
        let red = pixels.colorAt(x: 5, y: 5)!.usingColorSpace(.deviceRGB)!
        let blue = pixels.colorAt(x: 55, y: 5)!.usingColorSpace(.deviceRGB)!
        try require(red.redComponent > 0.9 && blue.blueComponent > 0.9, "Do not change image content while copying")
        try require(f.history.entries[0].kind == .image && f.history.preview(f.history.entries[0]) != nil,
                    "Image history must have a visible thumbnail")
        try f.history.copyImage(image())
        try require(f.history.entries.count == 1, "Identical copied images must deduplicate")
    }

    static func nativeMediaRepresentations() throws {
        let f = Fixture(); defer { f.clean() }
        let gif = try f.history.makeMediaURL(fileExtension: "gif")
        let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        let cg = image().cgImage(forProposedRect: nil, context: nil, hints: nil)!
        for _ in 0..<2 { CGImageDestinationAddImage(destination, cg, nil) }
        try require(CGImageDestinationFinalize(destination), "Create animated GIF fixture")
        try f.history.copyMedia(gif)
        let gifEntry = f.history.entries[0]
        let gifData = try Data(contentsOf: gif)
        try require(gifEntry.kind == .gif && f.board.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) == gifData,
                    "Publish actual GIF bytes, including animation")
        let urls = f.board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        try require(urls?.first == gif, "The system must recognize GIF as a native copied file")
        let movie = try f.history.makeMediaURL(fileExtension: "mp4")
        try Data("movie file reference fixture".utf8).write(to: movie)
        try f.history.copyMedia(movie)
        let movieURLs = f.board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        try require(movieURLs?.first == movie && f.history.entries[0].kind == .video,
                    "Publish MP4 using the native file clipboard")
        try f.history.copy(gifEntry)
        try require(ClipboardSnapshot.read(f.board)?.fileURLs == [gif], "History must re-copy the original GIF file")
    }

    static func retentionAndInFlightMedia() async throws {
        let f = Fixture(); defer { f.clean() }
        let history = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults, limit: 1)
        let media = try history.makeMediaURL(fileExtension: "mp4")
        try Data("confirmed media fixture".utf8).write(to: media)
        try history.copyMedia(media)
        history.clear()
        try require(FileManager.default.fileExists(atPath: media.path), "Clearing history must keep the current clipboard file usable")
        let building = try history.makeMediaURL(fileExtension: "gif")
        try Data("unfinished media fixture".utf8).write(to: building)
        try history.copyText("next clipboard fixture")
        try require(!FileManager.default.fileExists(atPath: media.path), "Prune expired media after the clipboard releases it")
        try require(FileManager.default.fileExists(atPath: building.path), "Recording conversion output must survive history pruning")
        history.discardUnpublishedMedia(building)
        try require(!FileManager.default.fileExists(atPath: building.path), "Cancel must remove unpublished media")
        let external = f.folder.appendingPathComponent("user-file.txt")
        try Data("external file fixture".utf8).write(to: external)
        try ClipboardSnapshot.file(external).write(to: f.board)
        history.captureCurrent()
        await history.waitForPendingCapture()
        history.clear()
        try require(FileManager.default.fileExists(atPath: external.path), "Never delete an original copied file")
    }

    static func concealedAndCorruptData() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyText("public fixture")
        let concealed = ClipboardSnapshot(items: [[NSPasteboard.PasteboardType.string.rawValue: Data("synthetic private fixture".utf8),
            "org.nspasteboard.ConcealedType": Data([1])]])
        try concealed.write(to: f.board)
        f.history.poll()
        await f.history.waitForPendingCapture()
        try require(f.history.entries.count == 1 && f.history.entries[0].summary == "public fixture",
                    "Do not retain content marked concealed by its source")
        let corrupt = Data("not a clipboard history index".utf8)
        try corrupt.write(to: f.folder.appendingPathComponent("history.json"))
        let reopened = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults)
        try reopened.copyText("copying still works")
        let unchanged = try Data(contentsOf: f.folder.appendingPathComponent("history.json"))
        try require(unchanged == corrupt && f.board.string(forType: .string) == "copying still works",
                    "Preserve a corrupt index while keeping clipboard copy available")
    }

    static func missingFilesAndNavigation() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyText("First fixture")
        try f.history.copyText("Second fixture")
        f.history.prepareForDisplay()
        await f.history.waitForPendingCapture()
        f.history.moveSelection(1)
        try require(f.history.entries[1].id == f.history.selectedID, "Keyboard navigation selects older content")
        f.history.search = "First"
        try require(f.history.filteredEntries.count == 1, "Search clipboard text")
        let file = f.folder.appendingPathComponent("missing.txt")
        try Data("file fixture".utf8).write(to: file)
        try ClipboardSnapshot.file(file).write(to: f.board)
        f.history.captureCurrent()
        await f.history.waitForPendingCapture()
        let entry = f.history.entries[0]
        try FileManager.default.removeItem(at: file)
        try f.history.copyText("preserve current clipboard")
        var rejected = false
        do { try f.history.copy(entry) } catch ClipboardFailure.missing { rejected = true }
        try require(rejected && f.board.string(forType: .string) == "preserve current clipboard",
                    "A missing file must not replace the current clipboard")
    }

    static func removeSingleEntry() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyText("Oldest fixture")
        try f.history.copyText("Middle fixture")
        try f.history.copyText("Newest fixture")
        f.history.prepareForDisplay()
        f.history.moveSelection(1)
        let middle = f.history.entries[1]
        try require(f.history.selectedID == middle.id, "Select the middle entry")
        f.history.remove(middle)
        try require(f.history.entries.map(\.summary) == ["Newest fixture", "Oldest fixture"],
                    "Removing an entry must keep every other entry in order")
        try require(f.history.selectedID == f.history.entries[1].id,
                    "Removing the selected entry must select the row that took its place")
        let reopened = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults)
        try require(reopened.entries.map(\.summary) == ["Newest fixture", "Oldest fixture"],
                    "A removed entry must stay removed after relaunch")
        try require(f.board.string(forType: .string) == "Newest fixture",
                    "Removing history must not change the current clipboard")
    }

    static func temporarySelectionCopy() async throws {
        let f = Fixture(); defer { f.clean() }
        let old = ClipboardSnapshot(items: [["public.utf8-plain-text": Data("old text".utf8),
                                            "public.html": Data("<b>old text</b>".utf8)],
                                           ["custom.type": Data([0, 1, 2])]])
        try old.write(to: f.board)
        let selected = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { _ in
            f.board.clearContents()
            let ok = f.board.setString(" selected words ", forType: .string)
            f.history.poll()
            return ok
        }
        try require(selected == "selected words" && ClipboardSnapshot.read(f.board)?.items == old.items,
                    "Temporary copy must read new text and restore every previous format")
        f.history.poll()
        try require(f.history.entries.isEmpty, "Selection translation must not add clipboard history")
        var staleAttempts = 0
        let stale = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { _ in
            staleAttempts += 1
            return true
        }
        try require(stale == nil && staleAttempts == 2 && ClipboardSnapshot.read(f.board)?.items == old.items,
                    "A dropped copy must be retried once, and never read old clipboard text")
        let race = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { _ in
            for text in ["selection", "newer copy"] {
                f.board.clearContents()
                f.board.setString(text, forType: .string)
            }
            return true
        }
        try require(race == nil && f.board.string(forType: .string) == "newer copy",
                    "A newer clipboard change must win")
    }

    /// An app that drops the first ⌘C must still be translated by the retry.
    static func droppedCopyIsRetriedOnTheSecondAttempt() async throws {
        let f = Fixture(); defer { f.clean() }
        try ClipboardSnapshot(items: [["public.utf8-plain-text": Data("old text".utf8)]]).write(to: f.board)
        var attempts = 0
        let text = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { attempt in
            attempts += 1
            guard attempt == 1 else { return true }
            f.board.clearContents()
            f.board.setString(" 飞书里选中的文字 ", forType: .string)
            return true
        }
        try require(text == "飞书里选中的文字" && attempts == 2 && f.board.string(forType: .string) == "old text",
                    "A copy dropped by the app must be retried once and still restore the clipboard")
    }

    /// Once the pasteboard change count moves (even with no types), no second ⌘C may be sent.
    static func movedPasteboardWithoutTypesDoesNotRetry() async throws {
        let f = Fixture(); defer { f.clean() }
        try ClipboardSnapshot(items: [["public.utf8-plain-text": Data("old text".utf8)]]).write(to: f.board)
        var attempts = 0
        let text = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { _ in
            attempts += 1
            f.board.clearContents()
            return true
        }
        try require(text == nil && attempts == 1,
                    "Once the pasteboard changed, selection copy must not issue a second ⌘C")
    }

    /// A clipboard that cannot be read back must not block the translation.
    static func unreadableClipboardStillReadsTheSelection() async throws {
        let f = Fixture(); defer { f.clean() }
        let concealed = ClipboardSnapshot(items: [["public.utf8-plain-text": Data("private".utf8),
                                                   "org.nspasteboard.ConcealedType": Data([1])]])
        try concealed.write(to: f.board)
        let text = await f.history.textFromSelectionCopy(sourceID: "test", stillFocused: { true }) { _ in
            f.board.clearContents()
            return f.board.setString("选中的文字", forType: .string)
        }
        try require(text == "选中的文字", "An unreadable clipboard must not block reading the selection")
        f.history.poll()
        try require(f.history.entries.isEmpty, "The temporary copy must stay out of the history")
    }

    /// Screenshot copies publish PNG only: the pasteboard still answers TIFF
    /// through the system's conversion, and history stays small.
    static func imageCopyPublishesPngOnly() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyImage(image())
        let item = f.board.pasteboardItems?.first
        try require(item?.types.map(\.rawValue) == [NSPasteboard.PasteboardType.png.rawValue],
                    "A copied screenshot must carry exactly one PNG representation")
        try require(f.board.data(forType: .tiff) != nil, "TIFF readers must still work through system conversion")
        try require(f.board.readObjects(forClasses: [NSImage.self], options: nil)?.isEmpty == false,
                    "Apps that read the pasteboard as an image must still get one")
        let payload = try Data(contentsOf: f.folder.appendingPathComponent("\(f.history.entries[0].id.uuidString).plist"))
        let stored = try PropertyListDecoder().decode(ClipboardSnapshot.self, from: payload)
        try require(stored.items.count == 1 && stored.items[0].count == 1,
                    "The history payload must not store a second image representation")
        let png = try ClipboardSnapshot.pngData(of: image())
        let f2 = Fixture(); defer { f2.clean() }
        try f2.history.copyImage(pngData: png)
        try require(f2.board.data(forType: .png) == png && f2.history.entries.count == 1,
                    "Pre-encoded PNG bytes must be published unchanged")
    }

    static func imagePickerFilterAndLoadChecks() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyImage(image())
        try f.history.copyText("plain text item")
        f.history.prepareForDisplay(initialFilter: .image, imagePickerMode: true)
        try require(f.history.filter == .image && f.history.isImagePickerMode,
                    "Opening clipboard for watermark image selection must default to image filter and picker mode")
        try require(f.history.filteredEntries.count == 1 && f.history.filteredEntries[0].kind == .image,
                    "Filtered entries must show only image items")
        try require(f.history.selectedID == f.history.filteredEntries[0].id,
                    "First image entry must be selected automatically")
        let loaded = f.history.loadImage(for: f.history.filteredEntries[0])
        try require(loaded?.0.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width == 64,
                    "loadImage(for:) must return full-resolution clipboard image")
        let textEntry = f.history.entries.first { $0.kind == .text }!
        try require(f.history.loadImage(for: textEntry) == nil,
                    "loadImage(for:) must return nil for plain text entries")
        f.history.prepareForDisplay()
        try require(f.history.filter == nil && !f.history.isImagePickerMode,
                    "Normal clipboard display must clear image filter and picker mode")
    }

    static func pinOrderingPersistenceAndDuplicateCopy() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyText("First fixture")
        try f.history.copyText("Second fixture")
        try f.history.copyText("Third fixture")
        let first = f.history.entries.first { $0.summary == "First fixture" }!
        let third = f.history.entries.first { $0.summary == "Third fixture" }!
        f.history.togglePin(first)
        try require(f.history.entries.map(\.summary) == ["First fixture", "Third fixture", "Second fixture"],
                    "Pinning moves the entry to the top of the list")
        try require(f.history.entries[0].isPinned, "Pinned entry carries its pinned flag")
        f.history.togglePin(third)
        try require(f.history.entries.map(\.summary) == ["Third fixture", "First fixture", "Second fixture"],
                    "Newly pinned entries stack at the top")
        try f.history.copy(first)
        try require(f.history.entries.count == 3, "Re-copying a pinned entry must not duplicate it")
        try require(f.history.entries.first?.summary == "First fixture" && f.history.entries.first?.isPinned == true,
                    "Re-copying a pinned entry keeps it pinned and moves it to the top")
        let reopened = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults)
        try require(reopened.entries.map(\.summary) == ["First fixture", "Third fixture", "Second fixture"],
                    "Pinned order survives relaunch")
        try require(reopened.entries.map(\.isPinned) == [true, true, false],
                    "Pinned flags survive relaunch")
        reopened.togglePin(reopened.entries[0])
        try require(reopened.entries.map(\.summary) == ["Third fixture", "First fixture", "Second fixture"],
                    "Unpinning moves the entry to the top of the unpinned section")
        try require(reopened.entries.map(\.isPinned) == [true, false, false],
                    "Unpinning clears only that entry's flag")
    }

    static func pinnedEntriesSurviveRetentionLimitAndLegacyIndex() throws {
        let f = Fixture(); defer { f.clean() }
        try f.history.copyText("Keep pinned")
        try f.history.copyText("Expire me")
        let pinned = f.history.entries.first { $0.summary == "Keep pinned" }!
        f.history.togglePin(pinned)
        let indexURL = f.folder.appendingPathComponent("history.json")
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as! [[String: Any]]
        let oldDate = Date().addingTimeInterval(-60 * 24 * 3600).timeIntervalSinceReferenceDate
        for index in raw.indices { raw[index]["createdAt"] = oldDate }
        try JSONSerialization.data(withJSONObject: raw).write(to: indexURL)
        let reopened = ClipboardHistory(directory: f.folder, pasteboard: f.board, preferences: f.defaults)
        try require(reopened.entries.map(\.summary) == ["Keep pinned"] && reopened.entries[0].isPinned,
                    "Pinned entries survive retention while expired unpinned entries are removed")

        let limited = Fixture(); defer { limited.clean() }
        let history = ClipboardHistory(directory: limited.folder, pasteboard: limited.board,
                                       preferences: limited.defaults, limit: 1)
        try history.copyText("Pinned fixture")
        history.togglePin(history.entries[0])
        try history.copyText("Newer fixture")
        try history.copyText("Newest fixture")
        try require(history.entries.map(\.summary) == ["Pinned fixture", "Newest fixture"],
                    "Pinned entries are kept in addition to the unpinned history limit")
        try require(history.entries.map(\.isPinned) == [true, false],
                    "Only the retained unpinned entry loses its pinned flag")

        let legacy = Fixture(); defer { legacy.clean() }
        try legacy.history.copyText("Legacy fixture")
        let legacyIndex = legacy.folder.appendingPathComponent("history.json")
        var legacyRaw = try JSONSerialization.jsonObject(with: Data(contentsOf: legacyIndex)) as! [[String: Any]]
        legacyRaw[0].removeValue(forKey: "isPinned")
        try JSONSerialization.data(withJSONObject: legacyRaw).write(to: legacyIndex)
        let legacyReopened = ClipboardHistory(directory: legacy.folder, pasteboard: legacy.board,
                                               preferences: legacy.defaults)
        try require(legacyReopened.entries.count == 1 && !legacyReopened.entries[0].isPinned,
                    "History entries written before pinning decode as unpinned")
    }

    static func previewHelpersReturnFullTextAndMediaFile() throws {
        let f = Fixture(); defer { f.clean() }
        let longText = String(repeating: "完整预览文字 preview ", count: 160)
        try f.history.copyText(longText)
        let textEntry = f.history.entries[0]
        try require(textEntry.kind == .text && textEntry.summary.count == 1000,
                    "Text row summary stays capped for compact display")
        try require(f.history.fullText(for: textEntry) == longText,
                    "Hover preview helper returns the complete text, not the summary prefix")
        try require(f.history.previewData(for: textEntry).text == longText,
                    "Hover preview data carries the complete text")
        try require(f.history.mediaFileURL(for: textEntry) == nil,
                    "Text entries have no media preview file")
        let gif = try f.history.makeMediaURL(fileExtension: "gif")
        let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        let cg = image().cgImage(forProposedRect: nil, context: nil, hints: nil)!
        for _ in 0..<2 { CGImageDestinationAddImage(destination, cg, nil) }
        try require(CGImageDestinationFinalize(destination), "Create animated GIF fixture")
        try f.history.copyMedia(gif)
        let gifEntry = f.history.entries[0]
        try require(gifEntry.kind == .gif && f.history.mediaFileURL(for: gifEntry)?.standardizedFileURL == gif.standardizedFileURL,
                    "GIF hover preview resolves the backing file")
        let gifPreview = f.history.previewData(for: gifEntry)
        try require(gifPreview.image != nil && gifPreview.mediaURL?.standardizedFileURL == gif.standardizedFileURL,
                    "GIF hover preview data includes an animatable image and its file")
        try require(f.history.fullText(for: gifEntry) == nil,
                    "Media entries have no full-text preview")
        try f.history.copyImage(image())
        let imageEntry = f.history.entries[0]
        try require(f.history.loadImage(for: imageEntry) != nil && f.history.mediaFileURL(for: imageEntry) == nil,
                    "Image hover preview loads the full image without relying on a media file")
        let imagePreview = f.history.previewData(for: imageEntry)
        try require(imagePreview.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width == 64,
                    "Image hover preview data carries the full-resolution image")
    }

    static func stalledRemotePasteboardTimesOutAndSkipsRetry() async throws {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            var readCalls = 0
            var shouldTimeout = true
            func nextAttempt() -> Bool {
                lock.lock(); defer { lock.unlock() }
                readCalls += 1
                return shouldTimeout
            }
            var calls: Int { lock.lock(); defer { lock.unlock() }; return readCalls }
            func setShouldTimeout(_ value: Bool) { lock.lock(); defer { lock.unlock() }; shouldTimeout = value }
        }
        let state = State()
        let f = Fixture(); defer { f.clean() }
        let history = ClipboardHistory(
            directory: f.folder,
            pasteboard: f.board,
            preferences: f.defaults,
            readTimeout: 0.12,
            selectionReadTimeout: 0.12,
            snapshotReader: { boardName, forRestoration, timeout in
                if state.nextAttempt() {
                    try? await Task.sleep(for: .milliseconds(250))
                    return .timedOut
                }
                return await ClipboardSnapshot.readWithTimeout(pasteboardName: boardName,
                                                               forRestoration: forRestoration,
                                                               timeout: timeout)
            }
        )
        defer { history.stop() }

        f.board.clearContents()
        f.board.setString("blocked remote copy", forType: .string)
        let started = Date()
        history.poll()
        try require(Date().timeIntervalSince(started) < 0.05,
                    "poll() must return immediately without blocking the main actor")
        await history.waitForPendingCapture()
        try require(history.entries.isEmpty && history.message.contains("超时"),
                    "Timed-out remote copy must not freeze or record garbage; got '\(history.message)'")
        try require(state.calls == 1, "Expected exactly 1 read attempt, got \(state.calls)")

        // Polling again on the exact same stalled changeCount must skip immediately.
        history.poll()
        await history.waitForPendingCapture()
        try require(state.calls == 1,
                    "Stalled changeCount must be skipped on subsequent polls")

        // A normal copy with a new changeCount must recover cleanly.
        state.setShouldTimeout(false)
        f.board.clearContents()
        f.board.setString("local recovery text", forType: .string)
        history.poll()
        await history.waitForPendingCapture()
        try require(history.entries.count == 1 && history.entries[0].summary == "local recovery text",
                    "Clipboard history must recover once a normal copy arrives")
    }

    static func selectionCopyTimeoutAndWorkerCap() async throws {
        final class Toggle: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
            func set(_ next: Bool) { lock.lock(); defer { lock.unlock() }; value = next }
        }
        let f = Fixture(); defer { f.clean() }
        // 1. Pre-copy snapshot timeout must abort cleanly without blocking or sticking `readingSelection`.
        let backupTimeoutHistory = ClipboardHistory(
            directory: f.folder,
            pasteboard: f.board,
            preferences: f.defaults,
            selectionReadTimeout: 0.1,
            snapshotReader: { _, _, _ in .timedOut }
        )
        defer { backupTimeoutHistory.stop() }
        let backupResult = await backupTimeoutHistory.textFromSelectionCopy(sourceID: "com.microsoft.rdc.macos",
                                                                            stillFocused: { true }) { _ in
            _ = f.board.setString("should not run", forType: .string)
            return true
        }
        try require(backupResult == nil && backupTimeoutHistory.lastSelectionReadTimedOut,
                    "Timed-out restoration snapshot must abort selection copy cleanly")

        // 2. Post-copy selection read timeout must return nil, set flag, and release `readingSelection`.
        let allowRead = Toggle()
        let selectionTimeoutHistory = ClipboardHistory(
            directory: f.folder,
            pasteboard: f.board,
            preferences: f.defaults,
            selectionReadTimeout: 0.1,
            selectionReader: { boardName, sourceID, timeout in
                if !allowRead.get() { return .timedOut }
                return await ClipboardSnapshot.readSelectionTextWithTimeout(pasteboardName: boardName,
                                                                            sourceID: sourceID,
                                                                            timeout: timeout)
            }
        )
        defer { selectionTimeoutHistory.stop() }
        try ClipboardSnapshot(items: [["public.utf8-plain-text": Data("existing".utf8)]]).write(to: f.board)
        let timedOut = await selectionTimeoutHistory.textFromSelectionCopy(sourceID: "com.microsoft.rdc.macos",
                                                                           stillFocused: { true }) { _ in
            f.board.clearContents()
            f.board.setString("blocked", forType: .string)
            return true
        }
        try require(timedOut == nil && selectionTimeoutHistory.lastSelectionReadTimedOut,
                    "Timed-out selection read must set lastSelectionReadTimedOut and return nil")

        allowRead.set(true)
        let recovered = await selectionTimeoutHistory.textFromSelectionCopy(sourceID: "local.app",
                                                                            stillFocused: { true }) { _ in
            f.board.clearContents()
            f.board.setString("recovered selection", forType: .string)
            return true
        }
        try require(recovered == "recovered selection" && !selectionTimeoutHistory.lastSelectionReadTimedOut,
                    "Selection copy must recover cleanly after a prior timeout")

        // 3. Dedicated runner must cap active workers and return `.busy` instead of spawning unbounded threads.
        let runner = PasteboardReadRunner(maxWorkers: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        let firstTask = Task.detached {
            await runner.run(timeout: 0.25) { () -> String? in
                started.signal()
                _ = gate.wait(timeout: .now() + 0.6)
                return "done"
            }
        }
        let waited = await Task.detached { started.wait(timeout: .now() + 1) }.value
        try require(waited == .success, "Stalled worker must start promptly")
        let second = await runner.run(timeout: 0.12) { () -> String? in "never" }
        guard case .busy = second else {
            gate.signal()
            _ = await firstTask.value
            throw Failure(message: "Runner must return .busy when capped workers are stalled")
        }
        let first = await firstTask.value
        guard case .timedOut = first else {
            gate.signal()
            throw Failure(message: "Stalled worker call must return .timedOut promptly")
        }
        gate.signal()
    }

    static func main() async {
        let unchanged = NSPasteboard.general.changeCount
        let checks: [(String, () async throws -> Void)] = [
            ("temporary_copy_restores_formats_and_rejects_stale_text", temporarySelectionCopy),
            ("dropped_copy_is_retried_on_the_second_attempt", droppedCopyIsRetriedOnTheSecondAttempt),
            ("moved_pasteboard_without_types_does_not_retry", movedPasteboardWithoutTypesDoesNotRetry),
            ("unreadable_clipboard_still_reads_the_selection", unreadableClipboardStillReadsTheSelection),
            ("stalled_remote_pasteboard_times_out_and_skips_retry", stalledRemotePasteboardTimesOutAndSkipsRetry),
            ("selection_copy_timeout_and_worker_cap", selectionCopyTimeoutAndWorkerCap),
            ("image_copy_publishes_png_only", imageCopyPublishesPngOnly),
            ("rich_text_multiple_items_and_relaunch", richTextAndPersistence),
            ("image_pixels_thumbnail_and_deduplication", imageCopyAndPreview),
            ("native_gif_and_video_file_clipboard", nativeMediaRepresentations),
            ("current_and_in_flight_media_lifetime", retentionAndInFlightMedia),
            ("concealed_content_and_corrupt_index", concealedAndCorruptData),
            ("missing_file_preserves_clipboard_and_keyboard_navigation", missingFilesAndNavigation),
            ("remove_single_entry_keeps_selection_and_clipboard", removeSingleEntry),
            ("image_picker_filter_and_load_checks", imagePickerFilterAndLoadChecks),
            ("pin_ordering_persistence_and_duplicate_copy", pinOrderingPersistenceAndDuplicateCopy),
            ("pinned_entries_survive_retention_limit_and_legacy_index", pinnedEntriesSurviveRetentionLimitAndLegacyIndex),
            ("preview_helpers_return_full_text_and_media_file", previewHelpersReturnFullTextAndMediaFile)
        ]
        var failures = 0
        for (name, run) in checks {
            do { try await run(); print("PASS \(name)") }
            catch { failures += 1; print("FAIL \(name): \(error.localizedDescription)") }
        }
        if NSPasteboard.general.changeCount != unchanged { failures += 1; print("FAIL tests_changed_system_clipboard") }
        print("\(checks.count - failures)/\(checks.count) clipboard checks passed")
        exit(failures == 0 ? 0 : 1)
    }
}
