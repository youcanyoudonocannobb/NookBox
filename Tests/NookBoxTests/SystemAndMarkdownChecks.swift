import Foundation

@main
struct SystemAndMarkdownChecks {
    @MainActor
    static func main() throws {
        // 1. Process parser with paths containing spaces + localized app name override
        let samplePS = """
            1     0 root               0.1   24864 Ss   10-02:10:00 /sbin/launchd
          512     1 alice             42.5  524288 R    01:12:30 /Applications/Visual Studio Code.app/Contents/MacOS/Electron
          888     1 alice              3.2  131072 S    00:45:10 /Applications/NookBox.app/Contents/MacOS/NookBox
         1024   512 alice             12.0  262144 S    00:08:05 /usr/local/bin/node
        """
        let apps: [Int32: RunningAppSnapshot] = [
            512: RunningAppSnapshot(localizedName: "VS Code", bundleIdentifier: "com.microsoft.VSCode", bundlePath: "/Applications/Visual Studio Code.app", launchDate: nil)
        ]
        let parsed = SystemProcessMonitor.parsePSOutput(samplePS, runningApps: apps, currentPID: 888, usePhysicalFootprint: false)
        precondition(parsed.count == 4, "Expected 4 parsed processes, got \(parsed.count)")
        let vscode = parsed.first { $0.pid == 512 }!
        precondition(vscode.name == "VS Code", "Should use running app localized name")
        precondition(vscode.executablePath == "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", "Should preserve spaces in path")
        precondition(vscode.memoryBytes == 524288 * 1024, "Memory bytes should match RSS * 1024")
        precondition(parsed.first { $0.pid == 1 }!.isSystemProtected, "PID 1 must be protected")
        precondition(parsed.first { $0.pid == 888 }!.isSystemProtected, "Current PID must be protected")
        precondition(!vscode.isSystemProtected, "Normal user process should not be protected")

        // 2. Process sorting by Memory, CPU, PID, Name
        let byMemDesc = SystemProcessMonitor.sort(parsed, by: .memory, ascending: false)
        precondition(byMemDesc.map(\.pid) == [512, 1024, 888, 1], "Memory descending sort failed")
        let byCPUDesc = SystemProcessMonitor.sort(parsed, by: .cpu, ascending: false)
        precondition(byCPUDesc.map(\.pid) == [512, 1024, 888, 1], "CPU descending sort failed")
        let byPIDAsc = SystemProcessMonitor.sort(parsed, by: .pid, ascending: true)
        precondition(byPIDAsc.map(\.pid) == [1, 512, 888, 1024], "PID ascending sort failed")
        let byNameAsc = SystemProcessMonitor.sort(parsed, by: .name, ascending: true)
        precondition(byNameAsc.map(\.name) == ["launchd", "node", "NookBox", "VS Code"], "Name ascending sort failed: \(byNameAsc.map(\.name))")

        // 3. Process search filter (name, PID, user, bundleID)
        precondition(SystemProcessMonitor.filter(parsed, query: "1024").map(\.pid) == [1024], "PID filter failed")
        precondition(SystemProcessMonitor.filter(parsed, query: "microsoft").map(\.pid) == [512], "BundleID filter failed")
        precondition(SystemProcessMonitor.filter(parsed, query: "root").map(\.pid) == [1], "User filter failed")

        // 4. Markdown heading extraction (ignores headings inside fenced code blocks)
        let md = """
        # Title One
        Some paragraph with **bold** text.
        ```bash
        # not a heading inside code
        echo hi
        ```
        ## Section 2
        ### Subsection 2.1
        中文测试 words here
        """
        let headings = MarkdownDocumentTools.extractHeadings(from: md)
        precondition(headings.count == 3, "Expected 3 headings, got \(headings.count)")
        precondition(headings[0].level == 1 && headings[0].title == "Title One")
        precondition(headings[1].level == 2 && headings[1].title == "Section 2")
        precondition(headings[2].level == 3 && headings[2].title == "Subsection 2.1")

        // 5. Markdown word stats & HTML generation
        let stats = MarkdownDocumentTools.stats(of: md)
        precondition(stats.lines == 9, "Expected 9 lines, got \(stats.lines)")
        precondition(stats.words >= 15, "Expected >= 15 CJK+Latin words, got \(stats.words)")
        let html = MarkdownDocumentTools.standaloneExportHTML(markdown: md, title: "Test", dark: true, accentHex: "#2563EB")
        precondition(html.contains("<title>Test</title>") && html.contains("window.__setMarkdown"), "HTML export shell invalid")

        // 6. Quick system controls (Audio, Input Source, Wi-Fi, Bluetooth)
        let audio = SystemAudioControls.read()
        precondition(audio.effectivePercent >= 0 && audio.effectivePercent <= 100, "Audio percent out of range")
        let input = SystemInputSourceControls.read()
        precondition(!input.sources.isEmpty, "Should detect at least one enabled macOS keyboard input source")
        _ = SystemWiFiControls.read()
        _ = SystemBluetoothControls.read()

        print("PASS process_ps_parsing_and_protection")
        print("PASS process_sorting_memory_cpu_pid_name")
        print("PASS process_search_filtering")
        print("PASS markdown_heading_extraction")
        print("PASS markdown_stats_and_html_export")
        print("PASS quick_system_controls_audio_input_wifi_bt")
        print("6/6 System & Markdown checks passed")
    }
}
