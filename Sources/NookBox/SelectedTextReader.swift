import AppKit
import ApplicationServices
import Carbon

struct SelectedTextSelection {
    let text: String
    let bounds: CGRect?
}

enum SelectedTextReader {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Debug aid for the launcher paste path: set
    /// `defaults write dev.nookbox.screenshot launcherPasteDiagnostics -bool true`
    /// to append one line per attempt to /tmp/nookbox-paste.log. Only UI roles
    /// are recorded, never the pasted text.
    static var diagnosticsEnabled: Bool {
        UserDefaults.standard.bool(forKey: "launcherPasteDiagnostics")
    }

    private static let diagnosticURL = URL(fileURLWithPath: "/tmp/nookbox-paste.log")

    static func diagnose(_ message: String) {
        guard diagnosticsEnabled else { return }
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: diagnosticURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: diagnosticURL)
        }
    }

    @discardableResult
    static func requestAccess() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    enum Result {
        case selected(SelectedTextSelection), tryCopy, unavailable
    }

    // Web text-marker attributes, spelled out because SDKs before macOS 26
    // don't declare the constants.
    private static let selectedTextMarkerRange = "AXSelectedTextMarkerRange"
    private static let stringForTextMarkerRange = "AXStringForTextMarkerRange"
    private static let boundsForTextMarkerRange = "AXBoundsForTextMarkerRange"

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func read(applicationPID: pid_t) -> Result {
        guard isTrusted, !IsSecureEventInputEnabled() else { return .unavailable }
        let app = AXUIElementCreateApplication(applicationPID)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var focused = element(attribute(app, kAXFocusedUIElementAttribute))
        if focused == nil, let systemFocus = element(attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)) {
            var owner: pid_t = 0
            if AXUIElementGetPid(systemFocus, &owner) == .success, owner == applicationPID { focused = systemFocus }
        }
        // Web selections can belong to the web area above the focused link or paragraph.
        for _ in 0..<12 {
            guard let current = focused else { break }
            if attribute(current, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
                attribute(current, "AXProtectedContent") as? Bool == true { return .unavailable }
            let role = attribute(current, kAXRoleAttribute) as? String
            if role == kAXWindowRole || role == kAXApplicationRole { break }
            let range = attribute(current, kAXSelectedTextRangeAttribute)
            let nativeText = string(attribute(current, kAXSelectedTextAttribute))
            if let text = nativeText {
                return .selected(.init(text: text, bounds: bounds(current, range, kAXBoundsForRangeParameterizedAttribute)))
            }
            if let range, CFGetTypeID(range) == AXValueGetTypeID() {
                var span = CFRange()
                if AXValueGetValue(range as! AXValue, .cfRange, &span), span.length > 0 {
                    let text = string(parameter(current, kAXStringForRangeParameterizedAttribute, range))
                        ?? selectedSubstring(attribute(current, kAXValueAttribute) as? String, range: span)
                    if let text {
                        return .selected(.init(text: text, bounds: bounds(current, range, kAXBoundsForRangeParameterizedAttribute)))
                    }
                }
            }
            if let markers = attribute(current, selectedTextMarkerRange),
               let text = string(parameter(current, stringForTextMarkerRange, markers)) {
                return .selected(.init(text: text, bounds: bounds(current, markers, boundsForTextMarkerRange)))
            }
            focused = element(attribute(current, kAXParentAttribute))
        }
        // A caret with no selected range is not proof that nothing is selected:
        // Electron and web views keep the real selection in the web content and
        // only expose an insertion point here. Ask for a copy instead of giving up.
        return .tryCopy
    }

    private static func string(_ value: CFTypeRef?) -> String? {
        normalized(value as? String ?? (value as? NSAttributedString)?.string)
    }

    static func selectedSubstring(_ text: String?, range: CFRange) -> String? {
        guard let text, range.location >= 0, range.length > 0 else { return nil }
        let value = text as NSString
        guard range.location <= value.length, range.length <= value.length - range.location else { return nil }
        return normalized(value.substring(with: NSRange(location: range.location, length: range.length)))
    }

    private static func parameter(_ element: AXUIElement, _ name: String, _ argument: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, argument, &value) == .success else { return nil }
        return value
    }

    private static func bounds(_ element: AXUIElement, _ range: CFTypeRef?, _ name: String) -> CGRect? {
        guard let range, let boundsValue = parameter(element, name, range), CFGetTypeID(boundsValue) == AXValueGetTypeID() else {
            return nil
        }
        let value = boundsValue as! AXValue
        guard AXValueGetType(value) == .cgRect else { return nil }
        var bounds = CGRect.zero
        guard AXValueGetValue(value, .cgRect, &bounds),
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else { return nil }
        return bounds
    }

    /// Waits briefly for physical modifier keys from the triggering shortcut
    /// (such as `⌥` in `⌥D`) to be released before posting a synthetic `⌘C`, so
    /// Electron and web apps do not merge the held shortcut modifier into `⌘C`.
    static func waitForModifiersToRelease(timeoutMilliseconds: Int = 250) async {
        let tracked: CGEventFlags = [.maskAlternate, .maskControl, .maskShift, .maskCommand]
        let step = 15
        let attempts = max(0, timeoutMilliseconds / step)
        for _ in 0..<attempts {
            guard !Task.isCancelled else { return }
            if CGEventSource.flagsState(.hidSystemState).intersection(tracked).isEmpty { return }
            try? await Task.sleep(for: .milliseconds(step))
        }
    }

    /// Sends ⌘C to the frontmost app.
    ///
    /// Browsers and Electron apps (Feishu, for one) rebuild their input
    /// pipeline around the HID event tap, so events posted straight to the pid
    /// can be dropped there — the same reason `requestPaste` uses the tap. The
    /// first attempt goes through the tap; a second attempt, only made when the
    /// app wrote nothing at all, goes to the pid for apps that read their own
    /// event queue instead.
    static func requestCopy(in pid: pid_t, attempt: Int = 0) -> Bool {
        guard !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            if attempt == 0 { event.post(tap: .cghidEventTap) }
            else { event.postToPid(pid) }
        }
        diagnose("pid \(pid) posted ⌘C (attempt \(attempt))")
        return true
    }

    /// True when the frontmost app has a text field that accepts typing. Used
    /// to decide whether the launcher may paste into it.
    ///
    /// Browsers and Electron apps rarely expose the caret on the focused
    /// element: the editable node hangs below a web area, and the tree is only
    /// built once an accessibility client asks for it. So besides the focus
    /// chain this also scans the focused window for any editable element —
    /// pasting is harmless when the caret turns out to be elsewhere, while
    /// skipping the paste loses the feature entirely.
    static func hasTextInsertionPoint(in pid: pid_t) -> Bool {
        guard isTrusted, !IsSecureEventInputEnabled() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        var seeds: [AXUIElement] = []
        if let focused = element(attribute(app, kAXFocusedUIElementAttribute)) { seeds.append(focused) }
        if let systemFocus = element(attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)) {
            var owner: pid_t = 0
            if AXUIElementGetPid(systemFocus, &owner) == .success, owner == pid,
               !seeds.contains(where: { CFEqual($0, systemFocus) }) { seeds.append(systemFocus) }
        }
        var trace: [String] = []
        for seed in seeds {
            switch walkFocusChain(seed, trace: &trace) {
            case .accept: diagnose("pid \(pid) accept via focus chain: \(trace.joined(separator: " <- "))"); return true
            case .reject: diagnose("pid \(pid) reject (secure field): \(trace.joined(separator: " <- "))"); return false
            case .unknown: break
            }
        }
        // Web views and Electron apps keep the caret below the focused node, and
        // some expose no focused element at all. Look for any editable element
        // inside the focused window before giving up; a password field anywhere
        // in that window still blocks the paste.
        if let window = element(attribute(app, kAXFocusedWindowAttribute)) {
            switch scanWindow(window) {
            case .editable:
                diagnose("pid \(pid) accept via window scan; focus chain: \(trace.joined(separator: " <- "))")
                return true
            case .secureOnly:
                // The caret is unknown and the window holds a password field,
                // so pasting could land in it. Skip instead of guessing.
                diagnose("pid \(pid) reject (window holds a secure field); focus chain: \(trace.joined(separator: " <- "))")
                return false
            case .none:
                diagnose("pid \(pid) reject (no editable element); focus chain: \(trace.isEmpty ? "(empty)" : trace.joined(separator: " <- "))")
                return false
            }
        }
        diagnose("pid \(pid) no focused window; focus chain: \(trace.isEmpty ? "(empty)" : trace.joined(separator: " <- "))")
        return false
    }

    private enum FocusVerdict { case accept, reject, unknown }

    private static func walkFocusChain(_ seed: AXUIElement, trace: inout [String]) -> FocusVerdict {
        var focused: AXUIElement? = seed
        // Web content keeps its caret on an element above or below the focused node.
        for _ in 0..<12 {
            guard let current = focused else { break }
            trace.append(describe(current))
            if attribute(current, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
                attribute(current, "AXProtectedContent") as? Bool == true { return .reject }
            let role = attribute(current, kAXRoleAttribute) as? String
            if role == kAXWindowRole || role == kAXApplicationRole { return .unknown }
            if role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXComboBoxRole ||
                attribute(current, kAXSubroleAttribute) as? String == kAXSearchFieldSubrole { return .accept }
            if attribute(current, kAXSelectedTextRangeAttribute) != nil { return .accept }
            if attribute(current, selectedTextMarkerRange) != nil { return .accept }
            if let child = element(attribute(current, kAXFocusedUIElementAttribute)) {
                if case .accept = walkFocusChain(child, trace: &trace) { return .accept }
            }
            focused = element(attribute(current, kAXParentAttribute))
        }
        return .unknown
    }

    private static func describe(_ element: AXUIElement) -> String {
        let role = attribute(element, kAXRoleAttribute) as? String ?? "?"
        let subrole = attribute(element, kAXSubroleAttribute) as? String ?? "-"
        let range = attribute(element, kAXSelectedTextRangeAttribute) != nil
        let markers = attribute(element, selectedTextMarkerRange) != nil
        return "\(role)/\(subrole)\(range ? "+range" : "")\(markers ? "+markers" : "")"
    }

    private enum WindowScan { case editable, secureOnly, none }

    /// Breadth-first, bounded search for anything that can hold a caret.
    private static func scanWindow(_ root: AXUIElement) -> WindowScan {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        var sawSecureField = false
        var sawEditable = false
        // Every attribute read is a synchronous round trip into the target app,
        // so the budget stays small on purpose: a large browser tree would
        // otherwise stall the app we are about to paste into.
        while !queue.isEmpty, visited < 60 {
            let (current, depth) = queue.removeFirst()
            visited += 1
            AXUIElementSetMessagingTimeout(current, 0.05)
            if attribute(current, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
                attribute(current, "AXProtectedContent") as? Bool == true {
                sawSecureField = true
                continue
            }
            let role = attribute(current, kAXRoleAttribute) as? String
            if role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXComboBoxRole ||
                attribute(current, kAXSubroleAttribute) as? String == kAXSearchFieldSubrole { sawEditable = true }
            else if attribute(current, kAXSelectedTextRangeAttribute) != nil { sawEditable = true }
            else if attribute(current, selectedTextMarkerRange) != nil { sawEditable = true }
            guard depth < 6, let children = attribute(current, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            queue.append(contentsOf: children.prefix(24).map { ($0, depth + 1) })
        }
        // The caret position is unknown here, so a password field anywhere in
        // the window outranks an editable one.
        if sawSecureField { return .secureOnly }
        return sawEditable ? .editable : .none
    }

    /// Sends ⌘V to the frontmost app so a value lands at its caret.
    static func requestPaste(in pid: pid_t) -> Bool {
        guard !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            // Browsers and Electron apps rebuild their input pipeline around
            // the HID event tap; events posted straight to the pid can be
            // dropped there. The caller already verified the app is frontmost,
            // so a single HID post lands on it exactly once.
            event.post(tap: .cghidEventTap)
        }
        diagnose("pid \(pid) posted ⌘V")
        return true
    }

    static func normalized(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }
}
