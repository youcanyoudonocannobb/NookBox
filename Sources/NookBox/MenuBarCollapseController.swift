import AppKit
import ApplicationServices
import Foundation
import ObjectiveC

/// Which hiding engine powers menu bar collapse for the running macOS version.
enum MenuBarCollapseEngineKind: Equatable {
    /// macOS ≤ 26: two lightweight `NSStatusItem`s (`|`, `›`). Inflating the
    /// separator pushes everything to its left off screen.
    case separator
    /// macOS 27+: private `MenuBarClientCore` allow-list assertion paired with
    /// a dedicated toggle `NSStatusItem` (`›` / `‹`) that marks the collapse boundary.
    case nativeAllowList
}

/// Whether the collapse trio is laid out as `[separator][toggle][main icon]`
/// with no other app's icons in between (used by the macOS ≤ 26 separator
/// engine). macOS does not let an app query other apps' status items directly
/// without Accessibility, so this is derived from NookBox's own geometry.
enum MenuBarCollapseArrangement: Equatable {
    /// Status item windows are not laid out yet, so nothing can be concluded.
    case unavailable
    /// The three items are adjacent; collapsing hides whatever is to the left.
    case ready
    /// Another app's icons sit between our items; the user must ⌘-drag to fix.
    case needsRearrangement

    var needsGuidance: Bool { self == .needsRearrangement }
}

/// Actionable issue preventing menu bar collapse from hiding icons cleanly.
enum MenuBarCollapseIssue: Equatable {
    case none
    /// macOS ≤ 26: divider and chevron are not adjacent to the NookBox icon.
    case needsRearrangement
    /// macOS 27+: Accessibility permission is required to find icons left of NookBox.
    case needsAccessibility
    /// macOS 27+: running outside `/Applications` causes MenuBarAgent to hide NookBox itself.
    case outsideApplications
    /// macOS 27+: `MenuBarClientCore` is unavailable or refused permanently (e.g. entitlement gate).
    case unavailable
    /// macOS 27+: transient activation failure; will retry automatically.
    case activationFailed

    var needsGuidance: Bool { self != .none }
    var needsRearrangement: Bool { self == .needsRearrangement }
}

/// Value snapshot of a third-party menu bar icon position in AX coordinates
/// (origin at top-left of the primary display).
struct MenuBarIconEntry: Equatable, Sendable {
    let bundleID: String
    let frame: CGRect
}

/// Unread message / notification indicator reported by a collapsed app's Dock badge.
struct MenuBarUnreadItem: Equatable, Sendable {
    let bundleID: String
    let appName: String
    let badgeLabel: String
}

/// Pure state model and geometry helpers for menu bar icon collapsing.
struct MenuBarCollapseState: Equatable {
    static let expandedSeparatorLength: CGFloat = 18
    static let collapsedSeparatorLength: CGFloat = 10_000
    static let minimumSeparatorCollapsedLength: CGFloat = 500
    static let defaultAutoCollapseSeconds = 10
    static let autoCollapseOptions = [5, 10, 20, 30, 60]
    static let autoCollapseRange = 3...300

    /// Paired `[ ‹ | N ]` geometry used on macOS 27+ so the collapse/expand icon
    /// stays permanently adjacent to the NookBox icon and never drifts to the far left.
    static let arrowSlotWidth: CGFloat = 20
    static let slotDividerWidth: CGFloat = 2
    static let mainIconSlotWidth: CGFloat = 22
    static let compositeIconWidth: CGFloat = arrowSlotWidth + slotDividerWidth + mainIconSlotWidth // 44
    static let compositeIconHeight: CGFloat = 18
    /// Offset from the composite button center to the arrow icon's top-right badge dot.
    static let arrowBadgeOffsetX: CGFloat = -6.0
    /// Horizontal shift added to the NookBox icon's top-right update dot when paired.
    static let mainBadgeShiftXWhenPaired: CGFloat = 11.0


    /// Known messaging/collaboration apps whose menu bar icon may show an unread
    /// count (e.g. WeChat `[WeChat] 2`, Feishu/Lark) even when their Dock badge is disabled.
    static let messagingBundleIDs: Set<String> = [
        "com.tencent.xinWeChat",
        "com.tencent.WeWorkMac",
        "com.tencent.qq",
        "com.tencent.tim",
        "com.electron.lark",
        "com.electron.lark.iron",
        "com.bytedance.feishu",
        "com.bytedance.macos.feishu",
        "com.larksuite.lark",
        "com.larksuite.larkApp",
        "com.alibaba.DingTalkMac",
        "com.tinyspeck.slackmacgap",
        "ru.keepcoder.Telegram",
        "org.telegram.desktop",
        "com.hnc.Discord",
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "com.apple.mail",
        "com.apple.MobileSMS"
    ]

    /// Match known messaging apps plus regional/enterprise bundle variants
    /// (excluding input methods and helper/renderer sub-processes).
    static func isMessagingBundle(_ bundleID: String) -> Bool {
        if messagingBundleIDs.contains(bundleID) {
            return true
        }
        let lower = bundleID.lowercased()
        let ignored = ["inputmethod", "wetype", ".helper", ".renderer", ".xplayer", ".weapp", "findersync"]
        if ignored.contains(where: { lower.contains($0) }) {
            return false
        }
        let keywords = ["feishu", "lark", "wechat", "wework", "dingtalk", "telegram", "slack", "discord", "teams"]
        return keywords.contains(where: { lower.contains($0) })
    }

    /// System processes that should always remain visible in native allow-list mode.
    static let systemExtraBundles: Set<String> = [
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.TextInputMenuAgent"
    ]

    var isEnabled: Bool
    var isCollapsed: Bool
    var autoCollapseEnabled: Bool
    var autoCollapseSeconds: Int

    init(
        isEnabled: Bool = false,
        isCollapsed: Bool = false,
        autoCollapseEnabled: Bool = false,
        autoCollapseSeconds: Int = MenuBarCollapseState.defaultAutoCollapseSeconds
    ) {
        self.isEnabled = isEnabled
        self.isCollapsed = isEnabled ? isCollapsed : false
        self.autoCollapseEnabled = autoCollapseEnabled
        self.autoCollapseSeconds = Self.clampedAutoCollapseSeconds(autoCollapseSeconds)
    }

    static func clampedAutoCollapseSeconds(_ seconds: Int) -> Int {
        min(max(seconds, autoCollapseRange.lowerBound), autoCollapseRange.upperBound)
    }

    /// Select the hiding engine for a given OS major version.
    /// macOS ≤ 26 uses the public separator-length engine; macOS 27+ uses the
    /// native `MenuBarClientCore` allow-list when available.
    static func engineKind(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        nativeAllowListAvailable: Bool = MenuBarAllowListBridge.isAvailable
    ) -> MenuBarCollapseEngineKind {
        if osMajorVersion >= 27 && nativeAllowListAvailable {
            return .nativeAllowList
        }
        return .separator
    }

    /// Safe collapsed separator width for macOS ≤ 25 covering the widest
    /// attached display without exceeding AppKit's 10,000 pt ceiling.
    static func separatorCollapsedLength(screenWidths: [CGFloat]) -> CGFloat {
        let widest = screenWidths.max() ?? 1728
        return max(minimumSeparatorCollapsedLength, min(widest * 2, collapsedSeparatorLength))
    }

    /// Classify the layout from the three status item *window* frames (AppKit
    /// screen coordinates). Contiguous items share an exact edge, so the
    /// expected order is `separator.maxX ≈ toggle.minX` and
    /// `toggle.maxX ≈ main.minX`. A wide gap means another app's icons are
    /// interleaved, which is what leaves nothing to the left of the separator.
    ///
    /// Only the toggle→main gap is meaningful while collapsed: the separator is
    /// deliberately wide then, and macOS may drop it from layout entirely. Pass
    /// `ignoringSeparator` in that state so the still-informative pair decides.
    static func arrangement(
        separator: CGRect?,
        toggle: CGRect?,
        main: CGRect?,
        tolerance: CGFloat = 8,
        ignoringSeparator: Bool = false
    ) -> MenuBarCollapseArrangement {
        guard let toggle, let main, toggle.width > 0, main.width > 0 else {
            return .unavailable
        }
        let toggleToMain = main.minX - toggle.maxX
        if toggleToMain < -tolerance || toggleToMain > tolerance {
            return .needsRearrangement
        }
        guard !ignoringSeparator else { return .ready }
        guard let separator, separator.width > 0 else { return .unavailable }
        let separatorToToggle = toggle.minX - separator.maxX
        if separatorToToggle < -tolerance || separatorToToggle > tolerance {
            return .needsRearrangement
        }
        return .ready
    }

    /// On macOS 26, `MenuBarAgent` can evict any single `NSStatusItem` wider
    /// than the remaining menu bar space instead of pushing icons offscreen.
    /// Compute the widest spacer that can sit cleanly between the left menu
    /// boundary (or notch right edge) and the toggle button.
    static func fittedCollapsedSeparatorLength(
        toggleMinX: CGFloat,
        screenMinX: CGFloat,
        rightAreaMinX: CGFloat? = nil,
        minimumLeftReserve: CGFloat = 240,
        safetyPadding: CGFloat = 24
    ) -> CGFloat {
        let leftFloor = max(screenMinX + minimumLeftReserve, rightAreaMinX ?? screenMinX)
        return max(120, floor(toggleMinX - leftFloor - safetyPadding))
    }

    /// Convert an AppKit screen-space rectangle (bottom-left origin on primary
    /// display) into Accessibility coordinates (top-left origin on primary display).
    static func cocoaRectToAXRect(_ cocoaRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: cocoaRect.minX,
            y: primaryScreenHeight - cocoaRect.maxY,
            width: cocoaRect.width,
            height: cocoaRect.height
        )
    }

    /// macOS 27's `MenuBarAgent` ignores allow-list entries for callers running
    /// outside `/Applications`, which would hide NookBox's own icon too.
    static func isInApplicationsFolder(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/Applications/") || path.hasPrefix("/System/Applications/")
    }

    /// Match the permanent entitlement-refusal errors introduced in macOS 27.4 Beta 1
    /// so we stop retrying and surface a clear status instead of looping.
    static func isPermanentNativeRefusal(domain: String, code: Int) -> Bool {
        (domain == "MenuBarClientCore.VisibilityRestrictionError" && code == 1) ||
        (domain == "MenuBarCore.VisibilityRestrictionXPCServerError" && code == 2)
    }

    static func isPermanentNativeRefusal(_ error: NSError, depth: Int = 0) -> Bool {
        if isPermanentNativeRefusal(domain: error.domain, code: error.code) {
            return true
        }
        guard depth < 4 else { return false }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
           isPermanentNativeRefusal(underlying, depth: depth + 1) {
            return true
        }
        if let multiple = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError],
           multiple.contains(where: { isPermanentNativeRefusal($0, depth: depth + 1) }) {
            return true
        }
        return false
    }

    /// Determine which bundle identifiers sit strictly to the left of the
    /// collapse boundary status item on the same display. Multi-icon apps that
    /// keep at least one icon on the visible (right) side remain visible.
    static func hiddenBundleIDs(
        items: [MenuBarIconEntry],
        boundaryMinX: CGFloat,
        screenMinX: CGFloat,
        screenMaxX: CGFloat,
        ownBundleID: String?,
        tolerance: CGFloat = 2
    ) -> Set<String> {
        var framesByBundle: [String: [CGRect]] = [:]
        for item in items {
            guard !item.bundleID.isEmpty,
                  item.bundleID != ownBundleID,
                  !systemExtraBundles.contains(item.bundleID),
                  item.frame.width > 0,
                  item.frame.midX >= screenMinX - 1,
                  item.frame.midX <= screenMaxX + 1 else {
                continue
            }
            framesByBundle[item.bundleID, default: []].append(item.frame)
        }
        var hidden = Set<String>()
        for (bundleID, frames) in framesByBundle {
            if !frames.isEmpty && frames.allSatisfy({ $0.maxX <= boundaryMinX + tolerance }) {
                hidden.insert(bundleID)
            }
        }
        return hidden
    }

    /// Build the allow-list sent to `MenuBarClientCore`. Every running app that
    /// is not explicitly hidden stays allowed, along with NookBox itself and
    /// core system extras.
    static func allowedBundleIDs(
        runningBundles: [String],
        hiddenBundles: Set<String>,
        ownBundleID: String?
    ) -> [String] {
        var allowed = Set(runningBundles.filter { !hiddenBundles.contains($0) })
        if let ownBundleID, !ownBundleID.isEmpty {
            allowed.insert(ownBundleID)
        }
        allowed.formUnion(systemExtraBundles)
        return allowed.sorted()
    }

    /// Normalize an app bundle URL path for reliable Dock `AXURL` matching.
    static func normalizedAppPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// Extract a non-empty unread badge label from a LaunchServices `StatusLabel` value.
    static func extractStatusLabel(_ raw: Any?) -> String? {
        guard let raw else { return nil }
        let text: String?
        if let dict = raw as? [String: Any] {
            if let str = dict["label"] as? String {
                text = str
            } else if let num = dict["label"] as? NSNumber {
                text = num.intValue > 0 ? num.stringValue : nil
            } else {
                text = nil
            }
        } else if let str = raw as? String {
            text = str
        } else if let num = raw as? NSNumber {
            text = num.intValue > 0 ? num.stringValue : nil
        } else {
            text = nil
        }
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "0",
              trimmed != "0+" else {
            return nil
        }
        return trimmed
    }

    /// Parse an unread badge count from a messaging app's menu bar AX title/description
    /// (for example `"2"`, `"99+"`, `"•"`, or `"WeChat 2"`). Rejects zeros, temperatures
    /// (`"7°C"`), percentages (`"100%"`), and timestamps (`"12:17"`).
    static func parseMenuBarUnreadLabel(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        if trimmed == "•" || trimmed == "●" {
            return "•"
        }
        // Reject weather, percentages, and clock formats.
        if trimmed.contains("°") || trimmed.contains("%") || trimmed.contains(":") {
            return nil
        }
        if trimmed.range(of: #"^\d+\+?$"#, options: .regularExpression) != nil {
            let digits = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "+"))
            if let value = Int(digits), value > 0 {
                return trimmed
            }
            return nil
        }
        // Match trailing count such as "WeChat 2" or "微信 (3)" / "Feishu [12]".
        if let range = trimmed.range(of: #"(?:^|[\s(\[（【])(\d+\+?)[)\]）】]?$"#, options: .regularExpression) {
            let candidate = String(trimmed[range])
                .trimmingCharacters(in: CharacterSet(charactersIn: " ()[]（）【】"))
            let digits = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "+"))
            if let value = Int(digits), value > 0 {
                return candidate
            }
        }
        return nil
    }

    /// Format a compact localized summary of collapsed apps with unread badges.
    static func unreadSummaryText(_ items: [MenuBarUnreadItem]) -> String {
        items.map { item in
            let label = item.badgeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if label.isEmpty || label == "•" || label == "●" {
                return item.appName
            }
            return "\(item.appName) (\(label))"
        }.joined(separator: "、")
    }

    /// Whether a click inside the paired `[ ‹ | N ]` status item hit the left
    /// collapse/expand icon rather than the NookBox icon.
    static func isArrowSlotClick(
        localX: CGFloat,
        buttonWidth: CGFloat,
        compositeWidth: CGFloat = MenuBarCollapseState.compositeIconWidth,
        arrowWidth: CGFloat = MenuBarCollapseState.arrowSlotWidth
    ) -> Bool {
        let leadingInset = max(0, (buttonWidth - compositeWidth) / 2)
        return localX >= 0 && localX <= leadingInset + arrowWidth + (slotDividerWidth / 2)
    }

    /// Composite `[ ‹ | N ]` image keeping the collapse/expand arrow permanently
    /// adjacent to NookBox's own icon on macOS 27+. Badges are rendered directly
    /// into the image so macOS 27's `MenuBarAgent` can never clip or drop subviews.
    static func compositeStatusImage(
        baseImage: NSImage,
        isCollapsed: Bool,
        hasUnreadBadge: Bool = false,
        hasUpdateBadge: Bool = false,
        foregroundColor: NSColor? = nil
    ) -> NSImage {
        let size = NSSize(width: compositeIconWidth, height: compositeIconHeight)
        let symbolName = isCollapsed ? "chevron.left" : "chevron.right"
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        let chevron = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        let preserveColor = !baseImage.isTemplate || hasUnreadBadge || hasUpdateBadge
        let arrowTint = foregroundColor ?? .labelColor

        let image = NSImage(size: size, flipped: false) { rect in
            if let chevron {
                let chevronSize = chevron.size
                let chevronRect = NSRect(
                    x: (arrowSlotWidth - chevronSize.width) / 2,
                    y: (rect.height - chevronSize.height) / 2,
                    width: chevronSize.width,
                    height: chevronSize.height
                )
                if preserveColor {
                    let mask = NSImage(size: chevronSize, flipped: false) { mRect in
                        chevron.draw(in: mRect)
                        arrowTint.setFill()
                        mRect.fill(using: .sourceAtop)
                        return true
                    }
                    mask.draw(in: chevronRect, from: .zero, operation: .sourceOver, fraction: 1)
                } else {
                    chevron.draw(in: chevronRect, from: .zero, operation: .sourceOver, fraction: 1)
                }
            }

            // Subtle vertical hairline separating the collapse icon and NookBox icon.
            let dividerColor: NSColor = preserveColor
                ? arrowTint.withAlphaComponent(0.28)
                : NSColor.black.withAlphaComponent(0.28)
            dividerColor.setFill()
            let dividerRect = NSRect(
                x: arrowSlotWidth + (slotDividerWidth - 0.75) / 2,
                y: 4,
                width: 0.75,
                height: rect.height - 8
            )
            NSBezierPath(roundedRect: dividerRect, xRadius: 0.375, yRadius: 0.375).fill()

            let iconAreaX = arrowSlotWidth + slotDividerWidth
            let baseSize = baseImage.size
            let scale = (baseSize.width > 0 && baseSize.height > 0)
                ? min(mainIconSlotWidth / baseSize.width, rect.height / baseSize.height, 1)
                : 1
            let drawSize = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
            let drawRect = NSRect(
                x: iconAreaX + (mainIconSlotWidth - drawSize.width) / 2,
                y: (rect.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            if baseImage.isTemplate && preserveColor {
                let tintedIcon = NSImage(size: drawSize, flipped: false) { iRect in
                    baseImage.draw(in: iRect)
                    arrowTint.setFill()
                    iRect.fill(using: .sourceAtop)
                    return true
                }
                tintedIcon.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                baseImage.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            }

            if hasUnreadBadge {
                let dotRect = NSRect(x: arrowSlotWidth - 7.5, y: rect.height - 7.5, width: 7.0, height: 7.0)
                NSColor.white.withAlphaComponent(0.95).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
                NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
                NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.9, dy: 0.9)).fill()
            }

            if hasUpdateBadge {
                let dotRect = NSRect(x: rect.width - 7.5, y: rect.height - 7.5, width: 7.0, height: 7.0)
                NSColor.white.withAlphaComponent(0.95).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
                NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
                NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.9, dy: 0.9)).fill()
            }
            return true
        }
        image.isTemplate = !preserveColor
        image.accessibilityDescription = "NookBox"
        return image
    }

    /// Standalone menu bar icon with the update red dot rendered directly into
    /// the `NSImage` so macOS 27 `MenuBarAgent` can never clip or drop subviews.
    static func badgedStatusImage(
        baseImage: NSImage,
        foregroundColor: NSColor? = nil
    ) -> NSImage {
        let size = NSSize(width: 22, height: 22)
        let iconTint = foregroundColor ?? .labelColor
        let image = NSImage(size: size, flipped: false) { rect in
            let baseSize = baseImage.size
            let maxSide: CGFloat = 18
            let scale = (baseSize.width > 0 && baseSize.height > 0)
                ? min(maxSide / baseSize.width, maxSide / baseSize.height, 1)
                : 1
            let drawSize = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
            let drawRect = NSRect(
                x: (rect.width - drawSize.width) / 2,
                y: (rect.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            if baseImage.isTemplate {
                let tintedIcon = NSImage(size: drawSize, flipped: false) { iRect in
                    baseImage.draw(in: iRect)
                    iconTint.setFill()
                    iRect.fill(using: .sourceAtop)
                    return true
                }
                tintedIcon.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                baseImage.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            }

            let dotRect = NSRect(x: rect.width - 7.5, y: rect.height - 7.5, width: 7.0, height: 7.0)
            NSColor.white.withAlphaComponent(0.95).setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: dotRect.insetBy(dx: 0.9, dy: 0.9)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "NookBox"
        return image
    }

    var separatorLength: CGFloat {
        isCollapsed ? Self.collapsedSeparatorLength : Self.expandedSeparatorLength
    }

    var toggleSymbolName: String {
        isCollapsed ? "chevron.left" : "chevron.right"
    }

    var toggleMenuTitleKey: String {
        isCollapsed ? "展开菜单栏图标" : "收起菜单栏图标"
    }

    var shouldScheduleAutoCollapse: Bool {
        isEnabled && !isCollapsed && autoCollapseEnabled
    }

    mutating func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled {
            isCollapsed = false
        }
    }

    mutating func toggle() {
        guard isEnabled else { return }
        isCollapsed.toggle()
    }

    mutating func collapse() {
        guard isEnabled else { return }
        isCollapsed = true
    }

    mutating func expand() {
        isCollapsed = false
    }
}

/// Runtime bridge to `MenuBarClientCore.framework` on macOS 27+.
/// Uses `MBAssessmentModeAssertion` with dynamic lookup so older macOS versions
/// and future OS changes degrade cleanly without crashing.
enum MenuBarAllowListBridge {
    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    private static let initSelector = NSSelectorFromString(
        "initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector = NSSelectorFromString(
        "activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")
    private static var systemItems: NSArray { (0..<64).map { NSNumber(value: $0) } as NSArray }

    private typealias InitFn =
        @convention(c) (UnsafeMutableRawPointer, Selector, NSArray, NSArray) -> UnsafeMutableRawPointer?
    private typealias ActivateFn =
        @convention(c) (
            AnyObject, Selector, AnyObject, @escaping @convention(block) @Sendable (NSError?) -> Void
        ) -> Void
    private typealias InvalidateFn = @convention(c) (AnyObject, Selector) -> Void

    private static let classes: (configuration: NSObject.Type, assertion: NSObject.Type)? = {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27,
              dlopen(frameworkPath, RTLD_NOW | RTLD_LOCAL) != nil,
              let configuration = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let assertion = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              class_getInstanceMethod(configuration, initSelector) != nil,
              class_getInstanceMethod(assertion, activateSelector) != nil,
              class_getInstanceMethod(assertion, invalidateSelector) != nil
        else { return nil }
        return (configuration, assertion)
    }()

    static var isAvailable: Bool { classes != nil }

    /// Activate an allow-list keeping only `allowedBundles` and system items visible.
    /// The returned handle must be invalidated when done; if this process exits,
    /// macOS automatically drops the restriction within ~1.5 seconds.
    static func activate(
        allowedBundles: [String],
        completion: @escaping @MainActor @Sendable (NSError?) -> Void
    ) -> NSObject? {
        guard let classes,
              let allocated = (classes.configuration as AnyObject).perform(NSSelectorFromString("alloc"))
        else { return nil }
        let initImp = class_getMethodImplementation(classes.configuration, initSelector)
        let initialize = unsafeBitCast(initImp, to: InitFn.self)
        guard let raw = initialize(
            allocated.toOpaque(),
            initSelector,
            systemItems,
            allowedBundles as NSArray
        ) else { return nil }
        let configuration = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
        let assertion = classes.assertion.init()
        let activateImp = class_getMethodImplementation(classes.assertion, activateSelector)
        let activate = unsafeBitCast(activateImp, to: ActivateFn.self)
        // `@escaping` is mandatory: XPC retains the completion block beyond this call.
        activate(assertion, activateSelector, configuration) { error in
            let capturedError = error
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(capturedError)
                }
            }
        }
        return assertion
    }

    static func invalidate(_ assertion: NSObject) {
        guard let classes else { return }
        let invalidateImp = class_getMethodImplementation(classes.assertion, invalidateSelector)
        let invalidate = unsafeBitCast(invalidateImp, to: InvalidateFn.self)
        invalidate(assertion, invalidateSelector)
    }
}

/// Off-main-thread Accessibility scanner for locating other apps' status item
/// positions on macOS 27+.
private enum MenuBarIconScanner {
    struct Candidate: Sendable {
        let bundleID: String
        let pid: pid_t
    }

    private static let scanQueue = DispatchQueue(
        label: "dev.nookbox.menuBarCollapse.axScan",
        qos: .userInitiated
    )

    static func scan(
        candidates: [Candidate],
        completion: @escaping @MainActor @Sendable ([MenuBarIconEntry]) -> Void
    ) {
        scanQueue.async {
            guard AXIsProcessTrusted() else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { completion([]) }
                }
                return
            }
            let deadline = Date().addingTimeInterval(3.0)
            var entries: [MenuBarIconEntry] = []
            for candidate in candidates {
                if Date() >= deadline { break }
                for frame in itemFrames(pid: candidate.pid) {
                    entries.append(MenuBarIconEntry(bundleID: candidate.bundleID, frame: frame))
                }
            }
            let result = entries
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(result) }
            }
        }
    }

    private static func itemFrames(pid: pid_t) -> [CGRect] {
        let app = AXUIElementCreateApplication(pid)
        guard let extrasBar = copyElement(app, attribute: "AXExtrasMenuBar") else { return [] }
        return copyChildren(extrasBar).compactMap { child in
            let frame = copyFrame(child)
            return frame.width > 0 ? frame : nil
        }
    }

    private static func copyElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let raw,
              CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { return nil }
        return (raw as! AXUIElement)
    }

    private static func copyChildren(_ element: AXUIElement) -> [AXUIElement] {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
              let children = raw as? [AXUIElement]
        else { return [] }
        return children
    }

    private static func copyFrame(_ element: AXUIElement) -> CGRect {
        var origin = CGPoint.zero
        var size = CGSize.zero
        if let posValue = copyValue(element, attribute: kAXPositionAttribute) {
            AXValueGetValue(posValue, .cgPoint, &origin)
        }
        if let sizeValue = copyValue(element, attribute: kAXSizeAttribute) {
            AXValueGetValue(sizeValue, .cgSize, &size)
        }
        return CGRect(origin: origin, size: size)
    }

    private static func copyValue(_ element: AXUIElement, attribute: String) -> AXValue? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let raw,
              CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        return (raw as! AXValue)
    }
}

/// Reads unread message badges for collapsed apps from three complementary
/// sources off the main thread:
/// 1. LaunchServices `StatusLabel` (fast, zero extra permissions, unaffected by Dock AX quirks)
/// 2. Dock `AXStatusLabel` (Accessibility fallback)
/// 3. Menu bar `AXExtrasMenuBar` title/description/value for known messaging apps
///    (catches apps like WeChat showing `[WeChat] 2` even if their Dock badge is disabled)
private enum DockUnreadBadgeScanner {
    struct Target: Sendable {
        let bundleID: String
        let appName: String
        let bundleFileName: String?
        let pid: pid_t
        let normalizedAppPath: String?
    }

    private typealias CopyRunningFn = @convention(c) (Int32, Int64) -> Unmanaged<CFArray>?
    private typealias CopyInfoFn = @convention(c) (Int32, AnyObject, CFArray?) -> Unmanaged<CFDictionary>?

    private static let lsFunctions: (copyRunning: CopyRunningFn, copyInfo: CopyInfoFn)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW),
              let symRunning = dlsym(handle, "_LSCopyRunningApplicationArray"),
              let symInfo = dlsym(handle, "_LSCopyApplicationInformation") else {
            return nil
        }
        return (
            unsafeBitCast(symRunning, to: CopyRunningFn.self),
            unsafeBitCast(symInfo, to: CopyInfoFn.self)
        )
    }()

    private static let scanQueue = DispatchQueue(
        label: "dev.nookbox.menuBarCollapse.dockBadges",
        qos: .utility
    )

    static func scan(
        dockPID: pid_t?,
        targets: [Target],
        completion: @escaping @MainActor @Sendable ([MenuBarUnreadItem]) -> Void
    ) {
        guard !targets.isEmpty else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion([]) }
            }
            return
        }
        scanQueue.async {
            let targetByBundle = Dictionary(
                targets.map { ($0.bundleID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            var foundByBundle: [String: MenuBarUnreadItem] = [:]

            // 1. LaunchServices StatusLabel (works without Accessibility and when Dock hides tiles).
            for (bundleID, label) in readLaunchServicesBadges() {
                if let target = targetByBundle[bundleID] {
                    foundByBundle[bundleID] = MenuBarUnreadItem(
                        bundleID: bundleID,
                        appName: target.appName,
                        badgeLabel: label
                    )
                }
            }

            if AXIsProcessTrusted() {
                // 2. Dock AXStatusLabel fallback for any target not yet reported.
                let missingAfterLS = targets.filter { foundByBundle[$0.bundleID] == nil }
                if let dockPID, !missingAfterLS.isEmpty {
                    for item in readDockAXBadges(dockPID: dockPID, targets: missingAfterLS) {
                        foundByBundle[item.bundleID] = item
                    }
                }

                // 3. Menu bar AX title/value fallback for known messaging apps (e.g. WeChat "2", Feishu).
                let missingMessaging = targets.filter {
                    foundByBundle[$0.bundleID] == nil && MenuBarCollapseState.isMessagingBundle($0.bundleID)
                }
                for target in missingMessaging {
                    if let label = readMenuBarUnreadLabel(pid: target.pid) {
                        foundByBundle[target.bundleID] = MenuBarUnreadItem(
                            bundleID: target.bundleID,
                            appName: target.appName,
                            badgeLabel: label
                        )
                    }
                }
            }

            let sorted = foundByBundle.values.sorted {
                $0.appName.localizedStandardCompare($1.appName) == .orderedAscending
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(sorted) }
            }
        }
    }

    private static func readLaunchServicesBadges() -> [String: String] {
        guard let lsFunctions,
              let apps = lsFunctions.copyRunning(-2, 0)?.takeRetainedValue() as? [AnyObject] else {
            return [:]
        }
        var badges: [String: String] = [:]
        for asn in apps {
            guard let dict = lsFunctions.copyInfo(-2, asn, nil)?.takeRetainedValue() as? [String: Any],
                  let bundleID = dict["CFBundleIdentifier"] as? String,
                  let label = MenuBarCollapseState.extractStatusLabel(dict["StatusLabel"]) else {
                continue
            }
            badges[bundleID] = label
        }
        return badges
    }

    private static func readDockAXBadges(dockPID: pid_t, targets: [Target]) -> [MenuBarUnreadItem] {
        let targetByPath = Dictionary(
            targets.compactMap { t in t.normalizedAppPath.map { ($0, t) } },
            uniquingKeysWith: { first, _ in first }
        )
        var targetByName: [String: Target] = [:]
        for t in targets {
            targetByName[t.appName.lowercased()] = t
            if let fileName = t.bundleFileName?.lowercased() {
                targetByName[fileName] = t
            }
        }

        let dockApp = AXUIElementCreateApplication(dockPID)
        AXUIElementSetMessagingTimeout(dockApp, 0.25)
        guard let dockChildren = copyChildren(dockApp) else { return [] }

        var found: [MenuBarUnreadItem] = []
        var seen = Set<String>()
        for list in dockChildren {
            guard let items = copyChildren(list) else { continue }
            for item in items {
                guard let raw = copyAny(item, attribute: "AXStatusLabel"),
                      let badge = MenuBarCollapseState.extractStatusLabel(raw) else {
                    continue
                }

                var matched: Target?
                if let url = copyURL(item, attribute: kAXURLAttribute) {
                    let path = MenuBarCollapseState.normalizedAppPath(url)
                    matched = targetByPath[path]
                }
                if matched == nil,
                   let title = copyString(item, attribute: kAXTitleAttribute)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() {
                    matched = targetByName[title]
                }

                if let matched, seen.insert(matched.bundleID).inserted {
                    found.append(MenuBarUnreadItem(
                        bundleID: matched.bundleID,
                        appName: matched.appName,
                        badgeLabel: badge
                    ))
                }
            }
        }
        return found
    }

    private static func readMenuBarUnreadLabel(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var barRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &barRaw) == .success,
              let barRaw,
              CFGetTypeID(barRaw) == AXUIElementGetTypeID(),
              let items = copyChildren(barRaw as! AXUIElement) else {
            return nil
        }
        for item in items {
            for attr in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                if let text = copyString(item, attribute: attr),
                   let badge = MenuBarCollapseState.parseMenuBarUnreadLabel(text) {
                    return badge
                }
            }
        }
        return nil
    }

    private static func copyChildren(_ element: AXUIElement) -> [AXUIElement]? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
              let children = raw as? [AXUIElement]
        else { return nil }
        return children
    }

    private static func copyAny(_ element: AXUIElement, attribute: String) -> Any? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else {
            return nil
        }
        return raw
    }

    private static func copyString(_ element: AXUIElement, attribute: String) -> String? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let string = raw as? String
        else { return nil }
        return string
    }

    private static func copyURL(_ element: AXUIElement, attribute: String) -> URL? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else {
            return nil
        }
        if let url = raw as? URL { return url }
        if let nsURL = raw as? NSURL { return nsURL as URL }
        return nil
    }
}

/// Small red notification dot drawn over the top-right corner of the collapse
/// arrow icon when a hidden app reports an unread badge. Defined here so
/// standalone test harnesses compiling only this controller stay self-contained.
final class MenuBarUnreadBadgeView: NSView {
    static let side: CGFloat = 8.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.95).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1.0, dy: 1.0)).fill()
    }
}

/// Dual-engine menu bar icon collapse controller:
/// - **macOS ≤ 26**: two lightweight `NSStatusItem`s (`|`, `›`) placed to the
///   left of the NookBox icon. Inflating the separator pushes icons off screen.
/// - **macOS 27+**: `MenuBarClientCore` allow-list assertion paired with a
///   distinct arrow icon rendered adjacent to the main NookBox status item
///   (`[ ‹ | N ]`) so it never drifts to the far left of the menu bar.
@MainActor
final class MenuBarCollapseController: NSObject {
    static let toggleAutosaveName = "dev.nookbox.menuBarCollapse.toggle"
    static let separatorAutosaveName = "dev.nookbox.menuBarCollapse.separator"

    private(set) var state = MenuBarCollapseState()
    private(set) var engineKind: MenuBarCollapseEngineKind = MenuBarCollapseState.engineKind()
    private(set) var arrangement: MenuBarCollapseArrangement = .unavailable
    private(set) var issue: MenuBarCollapseIssue = .none
    private(set) var unreadItems: [MenuBarUnreadItem] = []

    // macOS ≤ 26 separator engine items.
    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private var toggleUnreadBadge: NSView?
    private let usesDynamicCollapsedLength = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26

    // macOS 27+ native allow-list engine state.
    private var activeAssertion: NSObject?
    private var inFlightAssertions: [Int: NSObject] = [:]
    private var generation = 0
    private var activeAgentPID: pid_t?
    private var permanentlyRefused = false
    private var isScanning = false
    private var isScanningUnread = false
    private var lastHiddenBundles: Set<String> = []
    private var lastBoundaryMidX: CGFloat?
    private var lastScanDate: Date?
    private var lastAppliedAllowedBundles: [String]?

    // Timers and observers.
    private var autoCollapseTimer: Timer?
    private var arrangementTimer: Timer?
    private var watchdogTimer: Timer?
    private var unreadTimer: Timer?
    private var fitCheckTask: DispatchWorkItem?
    private var debounceTask: DispatchWorkItem?
    private var workspaceObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    var onCollapsedChanged: ((Bool) -> Void)?
    var onArrangementChanged: ((MenuBarCollapseArrangement) -> Void)?
    var onIssueChanged: ((MenuBarCollapseIssue) -> Void)?
    var onUnreadChanged: (([MenuBarUnreadItem]) -> Void)?
    var onMainItemAppearanceChanged: (() -> Void)?
    var onToggleAutoCollapse: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    /// The main NookBox status item, owned by the app delegate.
    var mainStatusItemProvider: (() -> NSStatusItem?)?

    /// True on macOS 27+ when collapse is enabled: renders the paired `[ ‹ | N ]`
    /// control inside the main status item so the arrow always stays adjacent to NookBox.
    var usesInlineChevron: Bool {
        engineKind == .nativeAllowList && state.isEnabled
    }

    func setup(initialState: MenuBarCollapseState) {
        engineKind = MenuBarCollapseState.engineKind()
        state = initialState

        switch engineKind {
        case .separator:
            ensureSeparatorItems()
        case .nativeAllowList:
            removeAllLegacyItems()
        }

        installObservers()
        apply(notify: false)

        if engineKind == .separator {
            scheduleArrangementCheck(after: 2.0)
        } else {
            startWatchdog()
        }
        updateUnreadTimerState()
    }

    func updatePreferences(
        enabled: Bool,
        autoCollapseEnabled: Bool,
        autoCollapseSeconds: Int
    ) {
        let wasCollapsed = state.isCollapsed
        state.setEnabled(enabled)
        state.autoCollapseEnabled = autoCollapseEnabled
        state.autoCollapseSeconds = MenuBarCollapseState.clampedAutoCollapseSeconds(autoCollapseSeconds)

        if engineKind == .nativeAllowList {
            onMainItemAppearanceChanged?()
        }

        apply(notify: state.isCollapsed != wasCollapsed)

        if engineKind == .separator {
            scheduleArrangementCheck(after: 0.6)
        } else {
            updateWatchdogState()
        }
        updateUnreadTimerState()
    }

    func refreshLocalization() {
        applyTooltipsAndAccessibility()
    }

    /// Re-evaluate layout / permission state on demand (e.g. after returning from Settings).
    func refreshArrangement() {
        guard state.isEnabled else {
            setArrangement(.unavailable)
            setIssue(.none)
            return
        }
        switch engineKind {
        case .separator:
            let next = MenuBarCollapseState.arrangement(
                separator: separatorItem?.button?.window?.frame,
                toggle: toggleItem?.button?.window?.frame,
                main: mainStatusItemProvider?()?.button?.window?.frame,
                ignoringSeparator: state.isCollapsed
            )
            setArrangement(next)
            setIssue(next == .needsRearrangement ? .needsRearrangement : .none)
            applyTooltipsAndAccessibility()
        case .nativeAllowList:
            evaluateNativeReadinessAndApply()
        }
    }

    func toggle() {
        guard state.isEnabled else { return }
        if engineKind == .nativeAllowList {
            if let blocker = nativeBlocker() {
                setIssue(blocker)
                return
            }
        }
        let wasCollapsed = state.isCollapsed
        state.toggle()
        apply(notify: state.isCollapsed != wasCollapsed)
    }

    func collapse() {
        guard state.isEnabled, !state.isCollapsed else { return }
        if engineKind == .nativeAllowList, let blocker = nativeBlocker() {
            setIssue(blocker)
            return
        }
        state.collapse()
        apply(notify: true)
    }

    func expand() {
        guard state.isCollapsed else { return }
        state.expand()
        apply(notify: true)
    }

    func stop() {
        cancelAutoCollapseTimer()
        arrangementTimer?.invalidate()
        arrangementTimer = nil
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        unreadTimer?.invalidate()
        unreadTimer = nil
        fitCheckTask?.cancel()
        fitCheckTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        releaseAllNativeAssertions()
        removeObservers()
    }

    /// Public entry point for showing the collapse context menu (used by
    /// right-clicking the paired arrow icon on macOS 27+).
    func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        if !unreadItems.isEmpty && state.isCollapsed {
            let unreadSummary = MenuBarCollapseState.unreadSummaryText(unreadItems)
            let unreadItem = NSMenuItem(
                title: "● \(unreadSummary) \(L("有新消息"))",
                action: #selector(menuExpandFromUnread),
                keyEquivalent: ""
            )
            unreadItem.target = self
            menu.addItem(unreadItem)
            menu.addItem(.separator())
        }

        let guidanceText: String?
        switch issue {
        case .needsRearrangement:
            guidanceText = L("分隔线左侧没有图标：请按住 ⌘ 把分隔线和箭头拖到 NookBox 图标左侧")
        case .needsAccessibility:
            guidanceText = L("需要辅助功能权限：请在偏好设置中授权")
        case .outsideApplications:
            guidanceText = L("需要放入应用程序文件夹才能收起图标")
        case .unavailable:
            guidanceText = L("当前系统暂不支持原生收起")
        case .activationFailed:
            guidanceText = L("收起暂时失败，稍后会自动重试")
        case .none:
            guidanceText = nil
        }
        if let guidanceText {
            let guidance = NSMenuItem(
                title: guidanceText,
                action: nil,
                keyEquivalent: ""
            )
            guidance.isEnabled = false
            menu.addItem(guidance)
            menu.addItem(.separator())
        }

        let toggleActionItem = NSMenuItem(
            title: L(state.toggleMenuTitleKey),
            action: #selector(menuToggle),
            keyEquivalent: ""
        )
        toggleActionItem.target = self
        toggleActionItem.image = NSImage(
            systemSymbolName: state.toggleSymbolName,
            accessibilityDescription: nil
        )
        menu.addItem(toggleActionItem)

        let autoItem = NSMenuItem(
            title: L("自动重新收起"),
            action: #selector(menuToggleAutoCollapse),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.state = state.autoCollapseEnabled ? .on : .off
        autoItem.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        menu.addItem(autoItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L("偏好设置…"),
            action: #selector(menuOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        button.highlight(false)
    }

    // MARK: - Separator engine (macOS ≤ 26)

    private func ensureToggleItem() {
        guard toggleItem == nil else { return }
        let toggle = NSStatusBar.system.statusItem(withLength: 20)
        toggle.autosaveName = Self.toggleAutosaveName
        toggle.menu = nil
        toggle.button?.target = self
        toggle.button?.action = #selector(handleToggleClick(_:))
        toggle.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        toggleItem = toggle
    }

    private func ensureSeparatorItems() {
        ensureToggleItem()
        guard separatorItem == nil else { return }
        let separator = NSStatusBar.system.statusItem(
            withLength: MenuBarCollapseState.expandedSeparatorLength
        )
        separator.autosaveName = Self.separatorAutosaveName
        separator.menu = nil
        separator.button?.target = nil
        separator.button?.action = nil
        separator.button?.sendAction(on: [])
        separator.button?.appearsDisabled = true
        separatorItem = separator
    }

    private func removeAllLegacyItems() {
        if let toggleItem {
            NSStatusBar.system.removeStatusItem(toggleItem)
            self.toggleItem = nil
        }
        toggleUnreadBadge = nil
        if let separatorItem {
            NSStatusBar.system.removeStatusItem(separatorItem)
            self.separatorItem = nil
        }
    }

    private func updateToggleButtonVisual() {
        guard let toggleItem else { return }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let toggleImage = NSImage(
            systemSymbolName: state.toggleSymbolName,
            accessibilityDescription: L(state.toggleMenuTitleKey)
        )?.withSymbolConfiguration(symbolConfig)
        toggleImage?.isTemplate = true
        toggleItem.button?.image = toggleImage
        toggleItem.isVisible = state.isEnabled
    }

    private func applySeparatorEngine(notify: Bool) {
        guard let toggleItem, let separatorItem else { return }

        if !state.isEnabled {
            cancelAutoCollapseTimer()
            arrangementTimer?.invalidate()
            arrangementTimer = nil
            fitCheckTask?.cancel()
            fitCheckTask = nil
            separatorItem.length = MenuBarCollapseState.expandedSeparatorLength
            separatorItem.button?.image = nil
            separatorItem.isVisible = false
            toggleItem.isVisible = false
            setArrangement(.unavailable)
            setIssue(.none)
            if notify { onCollapsedChanged?(state.isCollapsed) }
            return
        }

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let toggleImage = NSImage(
            systemSymbolName: state.toggleSymbolName,
            accessibilityDescription: L(state.toggleMenuTitleKey)
        )?.withSymbolConfiguration(symbolConfig)
        toggleImage?.isTemplate = true
        toggleItem.button?.image = toggleImage
        toggleItem.isVisible = true

        separatorItem.button?.image = state.isCollapsed ? nil : Self.makeSeparatorImage()
        separatorItem.isVisible = true
        if state.isCollapsed {
            if usesDynamicCollapsedLength {
                fitCollapsedSeparatorLength()
            } else {
                let widths = NSScreen.screens.map { $0.frame.width }
                separatorItem.length = MenuBarCollapseState.separatorCollapsedLength(screenWidths: widths)
            }
        } else {
            fitCheckTask?.cancel()
            fitCheckTask = nil
            separatorItem.length = MenuBarCollapseState.expandedSeparatorLength
            scheduleArrangementCheck(after: 0.6)
        }

        applyTooltipsAndAccessibility()
        rescheduleAutoCollapseTimer()
        if notify { onCollapsedChanged?(state.isCollapsed) }
    }

    private func scheduleArrangementCheck(after delay: TimeInterval) {
        arrangementTimer?.invalidate()
        guard engineKind == .separator, state.isEnabled else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshArrangement()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        arrangementTimer = timer
    }

    private func scheduleCollapsedRefit(delay: TimeInterval) {
        guard engineKind == .separator, usesDynamicCollapsedLength,
              state.isEnabled, state.isCollapsed else { return }
        fitCheckTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.fitCollapsedSeparatorLength()
        }
        fitCheckTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func fitCollapsedSeparatorLength(attempt: Int = 0, candidate: CGFloat? = nil) {
        guard engineKind == .separator, usesDynamicCollapsedLength,
              state.isEnabled, state.isCollapsed,
              let separatorItem, let toggleItem,
              let toggleWindow = toggleItem.button?.window,
              let screen = toggleWindow.screen ?? NSScreen.main else { return }

        let targetLength: CGFloat
        if let candidate {
            targetLength = candidate
        } else {
            let toggleMinX = toggleWindow.frame.minX
            if toggleWindow.frame.width <= 0 || toggleMinX <= screen.frame.minX + 1 {
                if attempt < 5 {
                    fitCheckTask?.cancel()
                    let retry = DispatchWorkItem { [weak self] in
                        self?.fitCollapsedSeparatorLength(attempt: attempt + 1)
                    }
                    fitCheckTask = retry
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: retry)
                }
                return
            }
            let rightAreaMinX = screen.auxiliaryTopRightArea?.minX
            targetLength = MenuBarCollapseState.fittedCollapsedSeparatorLength(
                toggleMinX: toggleMinX,
                screenMinX: screen.frame.minX,
                rightAreaMinX: rightAreaMinX
            )
        }

        let bounded = max(120, targetLength)
        if abs(separatorItem.length - bounded) > 0.5 {
            separatorItem.length = bounded
        }

        guard attempt < 10, bounded > 120 else { return }
        fitCheckTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.state.isEnabled, self.state.isCollapsed,
                  let sepWin = self.separatorItem?.button?.window,
                  let togWin = self.toggleItem?.button?.window else { return }
            if abs(sepWin.frame.maxX - togWin.frame.minX) > 2 {
                self.fitCollapsedSeparatorLength(attempt: attempt + 1, candidate: max(120, bounded - 60))
            }
        }
        fitCheckTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: task)
    }

    // MARK: - Native allow-list engine (macOS 27+)

    private func nativeBlocker() -> MenuBarCollapseIssue? {
        if permanentlyRefused || !MenuBarAllowListBridge.isAvailable {
            return .unavailable
        }
        if !MenuBarCollapseState.isInApplicationsFolder(Bundle.main.bundleURL) {
            return .outsideApplications
        }
        if !AXIsProcessTrusted() {
            return .needsAccessibility
        }
        return nil
    }

    private func applyNativeEngine(notify: Bool) {
        onMainItemAppearanceChanged?()

        if !state.isEnabled {
            cancelAutoCollapseTimer()
            debounceTask?.cancel()
            debounceTask = nil
            releaseAllNativeAssertions()
            setUnreadItems([])
            lastHiddenBundles = []
            lastBoundaryMidX = nil
            lastScanDate = nil
            setArrangement(.unavailable)
            setIssue(.none)
            updateUnreadTimerState()
            if notify { onCollapsedChanged?(state.isCollapsed) }
            return
        }

        setArrangement(.ready)

        if let blocker = nativeBlocker() {
            releaseAllNativeAssertions()
            setUnreadItems([])
            let wasCollapsed = state.isCollapsed
            if state.isCollapsed {
                state.expand()
            }
            setIssue(blocker)
            applyTooltipsAndAccessibility()
            rescheduleAutoCollapseTimer()
            updateUnreadTimerState()
            if notify || wasCollapsed != state.isCollapsed {
                onCollapsedChanged?(state.isCollapsed)
            }
            return
        }

        if issue == .needsAccessibility || issue == .outsideApplications || issue == .needsRearrangement {
            setIssue(.none)
        }

        if state.isCollapsed {
            collapseNative()
        } else {
            releaseAllNativeAssertions()
            setUnreadItems([])
            if issue == .activationFailed { setIssue(.none) }
            scheduleExpandedScan(delay: 0.6)
        }

        applyTooltipsAndAccessibility()
        rescheduleAutoCollapseTimer()
        updateUnreadTimerState()
        if notify { onCollapsedChanged?(state.isCollapsed) }
    }

    private func evaluateNativeReadinessAndApply() {
        guard engineKind == .nativeAllowList, state.isEnabled else { return }
        if let blocker = nativeBlocker() {
            releaseAllNativeAssertions()
            setIssue(blocker)
            return
        }
        if issue == .needsAccessibility || issue == .outsideApplications {
            setIssue(.none)
        }
        if state.isCollapsed {
            let currentAgent = Self.menuBarAgentPID()
            if activeAssertion == nil || (currentAgent != nil && currentAgent != activeAgentPID) {
                collapseNative()
            }
        } else {
            scheduleExpandedScan(delay: 0.4)
        }
    }

    private func scheduleExpandedScan(delay: TimeInterval) {
        debounceTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.scanUnrestricted(applyIfCollapsed: false)
        }
        debounceTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func collapseNative() {
        guard let boundaryItem = mainStatusItemProvider?(),
              boundaryItem.isVisible,
              let window = boundaryItem.button?.window,
              window.frame.width > 0 else {
            return
        }

        let currentMidX = window.frame.midX
        let cacheValid = lastScanDate.map { Date().timeIntervalSince($0) < 30 } ?? false
        let iconUnmoved = lastBoundaryMidX.map { abs($0 - currentMidX) <= 4 } ?? false

        if cacheValid && iconUnmoved && !lastHiddenBundles.isEmpty && activeAssertion == nil {
            activateNativeAllowList(hiddenBundles: lastHiddenBundles)
        } else {
            if activeAssertion != nil && !lastHiddenBundles.isEmpty {
                activateNativeAllowList(hiddenBundles: lastHiddenBundles)
                return
            }
            scanUnrestricted(applyIfCollapsed: true)
        }
    }

    private func scanUnrestricted(applyIfCollapsed: Bool) {
        guard engineKind == .nativeAllowList,
              state.isEnabled,
              nativeBlocker() == nil,
              !isScanning,
              let boundaryItem = mainStatusItemProvider?(),
              boundaryItem.isVisible,
              let window = boundaryItem.button?.window,
              window.frame.width > 0,
              let screen = window.screen ?? NSScreen.main else {
            return
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screen.frame.height
        let ownAXFrame = MenuBarCollapseState.cocoaRectToAXRect(window.frame, primaryScreenHeight: primaryHeight)
        let boundaryMinX = ownAXFrame.minX
        let boundaryMidX = window.frame.midX
        let screenMinX = screen.frame.minX
        let screenMaxX = screen.frame.maxX

        let candidates = NSWorkspace.shared.runningApplications.compactMap { app -> MenuBarIconScanner.Candidate? in
            guard app.processIdentifier != ownPID,
                  let bundleID = app.bundleIdentifier,
                  app.activationPolicy != .prohibited || MenuBarCollapseState.systemExtraBundles.contains(bundleID)
            else { return nil }
            return MenuBarIconScanner.Candidate(bundleID: bundleID, pid: app.processIdentifier)
        }

        isScanning = true
        MenuBarIconScanner.scan(candidates: candidates) { [weak self] entries in
            guard let self else { return }
            self.isScanning = false
            guard self.state.isEnabled else { return }

            let hidden = MenuBarCollapseState.hiddenBundleIDs(
                items: entries,
                boundaryMinX: boundaryMinX,
                screenMinX: screenMinX,
                screenMaxX: screenMaxX,
                ownBundleID: ownBundleID
            )
            self.lastHiddenBundles = hidden
            self.lastBoundaryMidX = boundaryMidX
            self.lastScanDate = Date()

            if applyIfCollapsed && self.state.isCollapsed {
                self.activateNativeAllowList(hiddenBundles: hidden)
                self.pollUnreadBadges()
            }
        }
    }

    private func activateNativeAllowList(hiddenBundles: Set<String>) {
        // Nothing to hide → release any active assertion so Now Playing, Focus,
        // and microphone/camera indicators remain visible.
        guard !hiddenBundles.isEmpty else {
            releaseAllNativeAssertions()
            setIssue(.none)
            return
        }

        let runningBundles = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard let bundleID = app.bundleIdentifier,
                  app.activationPolicy != .prohibited || MenuBarCollapseState.systemExtraBundles.contains(bundleID)
            else { return nil }
            return bundleID
        }
        let allowed = MenuBarCollapseState.allowedBundleIDs(
            runningBundles: runningBundles,
            hiddenBundles: hiddenBundles,
            ownBundleID: Bundle.main.bundleIdentifier
        )

        let currentAgentPID = Self.menuBarAgentPID()
        if activeAssertion != nil,
           lastAppliedAllowedBundles == allowed,
           currentAgentPID == activeAgentPID {
            return
        }

        generation += 1
        let requestGen = generation
        guard let pending = MenuBarAllowListBridge.activate(
            allowedBundles: allowed,
            completion: { [weak self] error in
                guard let self else { return }
                let handle = self.inFlightAssertions.removeValue(forKey: requestGen)
                if let error {
                    if let handle {
                        MenuBarAllowListBridge.invalidate(handle)
                    }
                    guard requestGen == self.generation else { return }
                    if MenuBarCollapseState.isPermanentNativeRefusal(error) {
                        self.permanentlyRefused = true
                        self.releaseAllNativeAssertions()
                        self.setUnreadItems([])
                        let wasCollapsed = self.state.isCollapsed
                        self.state.expand()
                        self.setIssue(.unavailable)
                        self.onMainItemAppearanceChanged?()
                        if wasCollapsed { self.onCollapsedChanged?(false) }
                    } else {
                        self.setIssue(.activationFailed)
                    }
                    return
                }

                // Swap seamlessly: only invalidate the old assertion after the
                // new one succeeds, so icons never flicker back in between.
                guard requestGen == self.generation,
                      self.state.isEnabled,
                      self.state.isCollapsed,
                      let handle else {
                    if let handle {
                        MenuBarAllowListBridge.invalidate(handle)
                    }
                    return
                }

                let previous = self.activeAssertion
                self.activeAssertion = handle
                self.activeAgentPID = Self.menuBarAgentPID()
                self.lastAppliedAllowedBundles = allowed
                self.setIssue(.none)
                if let previous {
                    MenuBarAllowListBridge.invalidate(previous)
                }
            }
        ) else {
            setIssue(.activationFailed)
            return
        }
        inFlightAssertions[requestGen] = pending
    }

    private func releaseAllNativeAssertions() {
        generation += 1
        for (_, handle) in inFlightAssertions {
            MenuBarAllowListBridge.invalidate(handle)
        }
        inFlightAssertions.removeAll()
        if let activeAssertion {
            MenuBarAllowListBridge.invalidate(activeAssertion)
            self.activeAssertion = nil
        }
        activeAgentPID = nil
        lastAppliedAllowedBundles = nil
    }

    private static func menuBarAgentPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent")
            .first?.processIdentifier
    }

    private func startWatchdog() {
        updateWatchdogState()
    }

    private func updateWatchdogState() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        guard engineKind == .nativeAllowList, state.isEnabled else { return }
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateNativeReadinessAndApply()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    // MARK: - Unread message badge monitor for collapsed icons

    private func setUnreadItems(_ next: [MenuBarUnreadItem]) {
        guard unreadItems != next else { return }
        unreadItems = next
        onUnreadChanged?(next)
        if engineKind == .separator {
            refreshSeparatorUnreadBadge()
            applyTooltipsAndAccessibility()
        } else {
            onMainItemAppearanceChanged?()
        }
    }

    private func updateUnreadTimerState() {
        unreadTimer?.invalidate()
        unreadTimer = nil
        guard state.isEnabled, state.isCollapsed else {
            setUnreadItems([])
            return
        }
        // Poll Dock tile badges every 2.5s while collapsed (cheap single-IPC check).
        pollUnreadBadges()
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollUnreadBadges()
            }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        unreadTimer = timer
    }

    private func pollUnreadBadges() {
        guard state.isEnabled, state.isCollapsed, !isScanningUnread else {
            if !state.isCollapsed { setUnreadItems([]) }
            return
        }
        let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
            .first?.processIdentifier

        let targetBundleIDs: Set<String>
        if engineKind == .nativeAllowList {
            targetBundleIDs = lastHiddenBundles
        } else {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            targetBundleIDs = Set(
                NSWorkspace.shared.runningApplications.compactMap { app in
                    guard app.processIdentifier != ownPID,
                          app.activationPolicy == .regular,
                          let bundleID = app.bundleIdentifier,
                          !MenuBarCollapseState.systemExtraBundles.contains(bundleID)
                    else { return nil }
                    return bundleID
                }
            )
        }
        guard !targetBundleIDs.isEmpty else {
            setUnreadItems([])
            return
        }

        let targets = NSWorkspace.shared.runningApplications.compactMap { app -> DockUnreadBadgeScanner.Target? in
            guard let bundleID = app.bundleIdentifier else { return nil }
            let directlyHidden = targetBundleIDs.contains(bundleID)
            let ownsHiddenHelper = !directlyHidden && app.activationPolicy == .regular && targetBundleIDs.contains { hiddenID in
                hiddenID.hasPrefix(bundleID + ".")
            }
            guard directlyHidden || ownsHiddenHelper else { return nil }
            let name = app.localizedName ?? bundleID
            let bundleFileName = app.bundleURL?.deletingPathExtension().lastPathComponent
            let path = app.bundleURL.map { MenuBarCollapseState.normalizedAppPath($0) }
            return DockUnreadBadgeScanner.Target(
                bundleID: bundleID,
                appName: name,
                bundleFileName: bundleFileName,
                pid: app.processIdentifier,
                normalizedAppPath: path
            )
        }

        isScanningUnread = true
        DockUnreadBadgeScanner.scan(dockPID: dockPID, targets: targets) { [weak self] items in
            guard let self else { return }
            self.isScanningUnread = false
            guard self.state.isEnabled, self.state.isCollapsed else {
                self.setUnreadItems([])
                return
            }
            self.setUnreadItems(items)
        }
    }

    private func refreshSeparatorUnreadBadge() {
        guard let button = toggleItem?.button else { return }
        if !unreadItems.isEmpty && state.isCollapsed {
            button.wantsLayer = true
            if toggleUnreadBadge == nil || toggleUnreadBadge?.superview !== button {
                toggleUnreadBadge?.removeFromSuperview()
                let dot = MenuBarUnreadBadgeView()
                dot.translatesAutoresizingMaskIntoConstraints = false
                dot.layer?.zPosition = 10
                button.addSubview(dot)
                NSLayoutConstraint.activate([
                    dot.widthAnchor.constraint(equalToConstant: MenuBarUnreadBadgeView.side),
                    dot.heightAnchor.constraint(equalToConstant: MenuBarUnreadBadgeView.side),
                    dot.centerXAnchor.constraint(equalTo: button.centerXAnchor, constant: 5.5),
                    dot.centerYAnchor.constraint(equalTo: button.centerYAnchor, constant: -5.5)
                ])
                toggleUnreadBadge = dot
            }
        }
        toggleUnreadBadge?.isHidden = unreadItems.isEmpty || !state.isCollapsed
        toggleUnreadBadge?.needsDisplay = true
    }

    // MARK: - Shared dispatch & observers

    private func apply(notify: Bool) {
        switch engineKind {
        case .separator:
            applySeparatorEngine(notify: notify)
        case .nativeAllowList:
            applyNativeEngine(notify: notify)
        }
    }

    private func setArrangement(_ next: MenuBarCollapseArrangement) {
        guard arrangement != next else { return }
        arrangement = next
        onArrangementChanged?(next)
    }

    private func setIssue(_ next: MenuBarCollapseIssue) {
        guard issue != next else { return }
        issue = next
        onIssueChanged?(next)
    }

    private func installObservers() {
        let shouldObserve = engineKind == .nativeAllowList || usesDynamicCollapsedLength
        guard shouldObserve else { return }
        if workspaceObserver == nil {
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.engineKind == .separator {
                        self.scheduleCollapsedRefit(delay: 0.15)
                        self.scheduleArrangementCheck(after: 0.4)
                    } else if self.state.isEnabled && !self.state.isCollapsed {
                        self.scheduleExpandedScan(delay: 0.8)
                    }
                }
            }
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleEnvironmentChange()
                }
            }
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleEnvironmentChange()
                }
            }
        }
    }

    private func handleEnvironmentChange() {
        if engineKind == .separator {
            scheduleCollapsedRefit(delay: 0.2)
            scheduleArrangementCheck(after: 0.4)
            return
        }
        guard state.isEnabled else { return }
        debounceTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.evaluateNativeReadinessAndApply()
        }
        debounceTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: task)
    }

    private func removeObservers() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func applyTooltipsAndAccessibility() {
        guard let toggleItem else { return }
        let toggleLabel = L(state.toggleMenuTitleKey)
        toggleItem.button?.setAccessibilityLabel(toggleLabel)

        guard let separatorItem else { return }
        let unreadHint = (!unreadItems.isEmpty && state.isCollapsed)
            ? "\(L("有新消息"))：\(MenuBarCollapseState.unreadSummaryText(unreadItems)) · \(L("点击展开"))"
            : nil
        let guidance = arrangement.needsGuidance ? L("分隔线左侧没有图标：请按住 ⌘ 把分隔线和箭头拖到 NookBox 图标左侧") : nil
        toggleItem.button?.toolTip = unreadHint ?? guidance ?? (state.isCollapsed
            ? L("点击展开已收起的图标（右键更多选项）")
            : L("点击收起左侧图标（右键更多选项）"))

        separatorItem.button?.toolTip = state.isCollapsed
            ? nil
            : (guidance ?? L("按住 ⌘ 拖动此分隔线，左侧图标将被收起"))
        separatorItem.button?.setAccessibilityLabel(L("菜单栏收缩分隔线"))
        refreshSeparatorUnreadBadge()
    }

    private func rescheduleAutoCollapseTimer() {
        cancelAutoCollapseTimer()
        guard state.shouldScheduleAutoCollapse, !issue.needsGuidance else { return }
        let interval = TimeInterval(state.autoCollapseSeconds)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.collapse()
            }
        }
        timer.tolerance = min(1.0, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        autoCollapseTimer = timer
    }

    private func cancelAutoCollapseTimer() {
        autoCollapseTimer?.invalidate()
        autoCollapseTimer = nil
    }

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp
           || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showContextMenu(from: sender)
            return
        }
        toggle()
    }

    @objc private func menuExpandFromUnread() {
        expand()
    }

    @objc private func menuToggle() {
        toggle()
    }

    @objc private func menuToggleAutoCollapse() {
        onToggleAutoCollapse?()
    }

    @objc private func menuOpenSettings() {
        onOpenSettings?()
    }

    private static func makeSeparatorImage() -> NSImage {
        let size = NSSize(width: 10, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let lineRect = NSRect(x: (rect.width - 1) / 2, y: 2.5, width: 1, height: rect.height - 5)
            let path = NSBezierPath(roundedRect: lineRect, xRadius: 0.5, yRadius: 0.5)
            NSColor.labelColor.withAlphaComponent(0.75).setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
