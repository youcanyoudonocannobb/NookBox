import AppKit
import SwiftUI

/// A TextEditor whose placeholder is laid out by a layout manager configured
/// exactly like the one that lays out typed text.
///
/// A SwiftUI `Text` stacked over a `TextEditor` drifts away from the caret by
/// several points (measured: 1 pt right and 8 pt low in the toolbox input),
/// because the two use different line metrics. Drawing the hint through the
/// editor's own container metrics puts the first glyph exactly where the first
/// typed glyph would appear.
struct PlaceholderTextEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var font: NSFont
    var lineSpacing: CGFloat = 0
    var textColor: NSColor = Palette.inkNS
    var placeholderColor: NSColor = Palette.mutedNS
    var accessibilityLabel: String = ""

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let contentSize = scrollView.contentSize
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(containerSize: NSSize(width: contentSize.width,
                                                              height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 5
        layoutManager.addTextContainer(container)

        let textView = PlaceholderTextView(frame: NSRect(origin: .zero, size: contentSize),
                                           textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFontPanel = false
        textView.usesInspectorBar = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = .zero
        textView.delegate = context.coordinator
        if !accessibilityLabel.isEmpty { textView.setAccessibilityLabel(accessibilityLabel) }
        context.coordinator.textView = textView
        context.coordinator.apply(parent: self)
        context.coordinator.setTextIfNeeded(text)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        context.coordinator.apply(parent: self)
        context.coordinator.setTextIfNeeded(text)
        textView.needsDisplay = true
    }

    static func paragraphStyle(lineSpacing: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        return style
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlaceholderTextEditor
        weak var textView: PlaceholderTextView?
        private var isUpdatingProgrammatically = false
        private var lastAppliedFont: NSFont?
        private var lastAppliedLineSpacing: CGFloat?
        private var lastAppliedTextColor: NSColor?
        private var lastAppliedPlaceholder: String?

        init(parent: PlaceholderTextEditor) { self.parent = parent }

        func apply(parent: PlaceholderTextEditor) {
            guard let textView else { return }
            let styleChanged = lastAppliedFont != parent.font
                || lastAppliedLineSpacing != parent.lineSpacing
                || lastAppliedTextColor != parent.textColor
            if styleChanged {
                let style = PlaceholderTextEditor.paragraphStyle(lineSpacing: parent.lineSpacing)
                textView.font = parent.font
                textView.textColor = parent.textColor
                textView.insertionPointColor = parent.textColor
                textView.defaultParagraphStyle = style
                textView.typingAttributes = [
                    .font: parent.font,
                    .foregroundColor: parent.textColor,
                    .paragraphStyle: style
                ]
                if !textView.hasMarkedText(), let storage = textView.textStorage, storage.length > 0 {
                    storage.addAttribute(.foregroundColor, value: parent.textColor,
                                         range: NSRange(location: 0, length: storage.length))
                }
                textView.placeholderColor = parent.placeholderColor
                textView.placeholderFont = parent.font
                textView.placeholderParagraphStyle = style
                lastAppliedFont = parent.font
                lastAppliedLineSpacing = parent.lineSpacing
                lastAppliedTextColor = parent.textColor
            }
            if lastAppliedPlaceholder != parent.placeholder {
                textView.placeholder = parent.placeholder
                lastAppliedPlaceholder = parent.placeholder
            }
            if !parent.accessibilityLabel.isEmpty {
                textView.setAccessibilityLabel(parent.accessibilityLabel)
            }
        }

        func setTextIfNeeded(_ value: String) {
            guard let textView, textView.string != value else { return }
            isUpdatingProgrammatically = true
            let selection = textView.selectedRange()
            textView.string = value
            let length = (value as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
            isUpdatingProgrammatically = false
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView else { return }
            parent.text = textView.string
            textView.needsDisplay = true
        }
    }
}

final class PlaceholderTextView: NSTextView {
    var placeholder = "" { didSet { needsDisplay = true } }
    var placeholderColor: NSColor = .secondaryLabelColor
    var placeholderFont: NSFont?
    var placeholderParagraphStyle: NSParagraphStyle?
    private var cursorTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func resetCursorRects() {
        discardCursorRects()
    }

    private func isPointerOverSelf(_ event: NSEvent) -> Bool {
        guard let window, window.isVisible, let contentView = window.contentView else { return false }
        let hit = contentView.hitTest(event.locationInWindow)
        guard hit === self || (hit?.isDescendant(of: self) ?? false) else { return false }
        let local = convert(event.locationInWindow, from: nil)
        return visibleRect.contains(local)
    }

    override func cursorUpdate(with event: NSEvent) {
        (isPointerOverSelf(event) ? NSCursor.iBeam : NSCursor.arrow).set()
    }

    override func mouseMoved(with event: NSEvent) {
        if isPointerOverSelf(event) {
            NSCursor.iBeam.set()
        }
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        super.mouseExited(with: event)
    }

    override func changeColor(_ sender: Any?) {
        // Plain-text inputs (such as QR URL text) must stay in their fixed
        // ink color and ignore color broadcasts from NSColorPanel.
    }

    override func changeAttributes(_ sender: Any?) {}

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawPlaceholderIfNeeded()
    }

    private func drawPlaceholderIfNeeded() {
        guard string.isEmpty, !placeholder.isEmpty, let container = textContainer else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: placeholderFont ?? font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: placeholderColor,
            .paragraphStyle: placeholderParagraphStyle ?? defaultParagraphStyle ?? NSParagraphStyle.default
        ]
        // Same container metrics as the caret, so the hint sits on the
        // insertion point instead of a few points away from it.
        let storage = NSTextStorage(attributedString: NSAttributedString(string: placeholder,
                                                                        attributes: attributes))
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let hint = NSTextContainer(size: NSSize(width: container.size.width,
                                                height: CGFloat.greatestFiniteMagnitude))
        hint.lineFragmentPadding = container.lineFragmentPadding
        manager.addTextContainer(hint)
        let glyphs = manager.glyphRange(for: hint)
        manager.drawGlyphs(forGlyphRange: glyphs, at: textContainerOrigin)
    }
}
