import Foundation

@main
struct PluginChecks {
    @MainActor
    static func main() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("nookbox-plugin-checks-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let suiteName = "dev.nookbox.plugin-checks.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let manager = PluginManager(rootURL: tempRoot, preferences: testDefaults)

        // 0. Dual-runtime native plugin registry, search, toggle & persistence
        precondition(manager.nativePlugins.count == NativePluginID.allCases.count, "All native plugin IDs must be registered in catalog")
        precondition(manager.isNativeEnabled(.json), "Toolbox JSON native plugin should be enabled by default")
        precondition(manager.isNativeEnabled(.systemMonitor), "System Monitor native plugin should be enabled by default")
        precondition(!manager.isNativeEnabled(.dockPreview), "Opt-in Dock Preview native plugin should default to disabled")

        let nativeHits = manager.matchingEnabledNativePlugins("xtjc")
        precondition(nativeHits.first?.nativeID == .systemMonitor, "Pinyin initials search should find System Monitor native plugin")
        let pdfHits = manager.matchingEnabledNativePlugins("pdf")
        precondition(pdfHits.first?.nativeID == .pdf, "Keyword search should find PDF Studio native plugin")

        var toggledEvents: [(NativePluginID, Bool)] = []
        manager.onNativePluginToggled = { id, enabled in toggledEvents.append((id, enabled)) }
        manager.setNativeEnabled(.pdf, enabled: false)
        precondition(!manager.isNativeEnabled(.pdf), "Disabling native plugin must take effect immediately")
        precondition(!manager.enabledToolboxTabRawValues.contains("pdf"), "Disabled Toolbox native plugin must be removed from enabledToolboxTabRawValues")
        precondition(!manager.matchingEnabledNativePlugins("pdf").contains(where: { $0.nativeID == .pdf }), "Disabled native plugin must not match in Launcher search")
        precondition(toggledEvents.count == 1 && toggledEvents[0].0 == .pdf && toggledEvents[0].1 == false, "Toggle must notify AppDelegate callback")

        // External sync must update state without firing callback back in a loop
        manager.syncExternalNativeState(.dockPreview, enabled: true)
        precondition(manager.isNativeEnabled(.dockPreview), "External sync should enable Dock Preview state")
        precondition(toggledEvents.count == 1, "External sync must not re-fire onNativePluginToggled")

        // Persistence roundtrip across manager reload
        let reloaded = PluginManager(rootURL: tempRoot, preferences: testDefaults)
        precondition(!reloaded.isNativeEnabled(.pdf), "Disabled default-on native plugin must persist")
        precondition(reloaded.isNativeEnabled(.dockPreview), "Enabled default-off native plugin must persist")

        // Runtime filtering (.native vs .web)
        let nativeOnly = manager.displayItems(query: "", category: nil, installedOnly: false, runtimeFilter: .native)
        precondition(nativeOnly.allSatisfy { $0.runtime == .native } && nativeOnly.count == manager.nativePlugins.count, "Native runtime filter must return only native plugins")
        let webOnly = manager.displayItems(query: "", category: nil, installedOnly: false, runtimeFilter: .web)
        precondition(webOnly.allSatisfy { $0.runtime == .web } && webOnly.count == manager.catalog.count, "Web runtime filter must return only web plugins")

        // 1. Catalog search by Chinese, English, keyword, and pinyin
        let regexHits = manager.displayItems(query: "zhengze", category: nil, installedOnly: false)
        precondition(regexHits.contains(where: { $0.id == "dev.nookbox.plugin.regex-lab" }), "Pinyin search should match Regex Lab")

        let cronHits = manager.displayItems(query: "cron", category: .developer, installedOnly: false)
        precondition(cronHits.first?.id == "dev.nookbox.plugin.cron-studio", "Keyword search should match Cron Studio")

        // 2. Install from catalog and verify Launcher search
        guard let regexCatalog = manager.catalog.first(where: { $0.id == "dev.nookbox.plugin.regex-lab" }),
              let timerCatalog = manager.catalog.first(where: { $0.id == "dev.nookbox.plugin.focus-timer" }) else {
            fatalError("Missing built-in catalog items")
        }
        let installedRegex = try manager.installCatalogItem(regexCatalog)
        let installedTimer = try manager.installCatalogItem(timerCatalog)
        precondition(fm.fileExists(atPath: installedRegex.entryURL.path), "Installed plugin entry HTML must exist")
        precondition(manager.installedPlugins.count == 2, "Expected 2 installed plugins")

        let launcherRegex = manager.matchingInstalledPlugins("正则")
        precondition(launcherRegex.first?.id == installedRegex.id, "Launcher search must find installed plugin")
        let launcherTimer = manager.matchingInstalledPlugins("fqz")
        precondition(launcherTimer.first?.id == installedTimer.id, "Launcher pinyin initials search must find Focus Timer")

        // 3. Per-plugin persistent storage
        manager.setStorageValue("42", forKey: "sessions", pluginID: installedTimer.id)
        precondition(manager.readStorage(for: installedTimer.id)["sessions"] == "42", "Plugin storage must persist values")
        manager.setStorageValue(nil, forKey: "sessions", pluginID: installedTimer.id)
        precondition(manager.readStorage(for: installedTimer.id)["sessions"] == nil, "Plugin storage must support removal")

        // 4. Import standalone HTML file
        let htmlFile = tempRoot.appendingPathComponent("QuickCalc.html")
        try "<html><body><h1>QuickCalc</h1></body></html>".write(to: htmlFile, atomically: true, encoding: .utf8)
        let importedHTML = try manager.importPlugin(from: htmlFile)
        precondition(importedHTML.manifest.name == "QuickCalc", "Standalone HTML import should derive name from filename")
        precondition(importedHTML.source == .localImport, "HTML import source should be .localImport")
        precondition(manager.matchingInstalledPlugins("quickcalc").first?.id == importedHTML.id, "Imported HTML plugin must appear in Launcher search")

        // 5. Export .nookplugin archive and re-import roundtrip
        let archiveURL = tempRoot.appendingPathComponent("exported.nookplugin")
        try manager.exportPlugin(importedHTML, to: archiveURL)
        precondition(fm.fileExists(atPath: archiveURL.path), "Exported .nookplugin archive must exist")

        var uninstalledIDs: [String] = []
        manager.onPluginUninstalled = { uninstalledIDs.append($0) }
        manager.uninstall(pluginID: importedHTML.id)
        precondition(uninstalledIDs == [importedHTML.id], "Uninstall must fire callback to close open window")
        precondition(!manager.isInstalled(importedHTML.id), "Uninstalled plugin must no longer be installed")

        let reimported = try manager.importPlugin(from: archiveURL)
        precondition(reimported.id == importedHTML.id, "Re-imported .nookplugin should preserve plugin ID")
        precondition(fm.fileExists(atPath: reimported.entryURL.path), "Re-imported entry HTML must exist")

        // 6. Path traversal rejection
        precondition(PluginManager.validatedEntryURL("../secret.html", in: tempRoot) == nil, "Must reject parent directory traversal")
        precondition(PluginManager.validatedEntryURL("/etc/passwd", in: tempRoot) == nil, "Must reject absolute paths")
        precondition(PluginManager.validatedEntryURL("index.html", in: tempRoot) != nil, "Valid relative entry must pass")

        // 7. Starter plugin creation
        let starter = try manager.createStarterPlugin()
        precondition(fm.fileExists(atPath: starter.entryURL.path), "Starter plugin must create index.html")

        print("PASS native_plugin_dual_runtime_and_persistence")
        print("PASS plugin_catalog_search_and_pinyin")
        print("PASS plugin_install_and_launcher_lookup")
        print("PASS plugin_storage_roundtrip")
        print("PASS plugin_html_import_export_reimport")
        print("PASS plugin_path_traversal_guard")
        print("PASS plugin_starter_creation")
        print("7/7 Plugin checks passed")
    }
}
