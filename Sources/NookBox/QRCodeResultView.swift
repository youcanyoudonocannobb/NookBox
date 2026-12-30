import AppKit
import SwiftUI

enum QRCodeResultLayout {
    static let width: CGFloat = 420
    static let maxHeight: CGFloat = 360
}

struct QRCodeResultView: View {
    @ObservedObject var model: AppModel
    let payloads: [String]
    let onClose: () -> Void
    var onCopy: ((String) -> Void)? = nil
    var onOpenLink: ((URL) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 28, height: 28)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("识别到二维码")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
                .background(QRPanelDragRegion())
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .background(Palette.ink.opacity(0.045), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 12))
                .accessibilityLabel(L("关闭"))
            }

            if payloads.count <= 4 {
                payloadList
            } else {
                QRFirstMouseScrollView(maxHeight: QRCodeResultLayout.maxHeight - 80) {
                    payloadList
                        .environment(\.locale, model.appLanguage.locale)
                        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
                }
            }
        }
        .padding(13)
        .frame(width: QRCodeResultLayout.width)
        .background { PorcelainBarBackground(cornerRadius: 12, shadowRadius: 14, shadowY: 5) }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onExitCommand(perform: onClose)
    }

    private var payloadList: some View {
        VStack(spacing: 6) {
            ForEach(Array(payloads.enumerated()), id: \.offset) { _, payload in
                QRCodePayloadRow(payload: payload, onCopy: onCopy, onOpenLink: onOpenLink)
            }
        }
    }
}

private struct QRCodePayloadRow: View {
    let payload: String
    var onCopy: ((String) -> Void)? = nil
    var onOpenLink: ((URL) -> Void)? = nil
    @StoredState private var hovered = false
    @StoredState private var linkHovered = false

    private var link: URL? { QRCodeTools.link(for: payload) }

    var body: some View {
        HStack(spacing: 8) {
            if let link {
                Button {
                    if let onOpenLink {
                        onOpenLink(link)
                    } else {
                        NSWorkspace.shared.open(link)
                    }
                } label: {
                    row(symbol: "safari", title: payload, isLink: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                .onHover { isHovering in
                    guard linkHovered != isHovering else { return }
                    linkHovered = isHovering
                    if isHovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .onDisappear {
                    if linkHovered {
                        linkHovered = false
                        NSCursor.pop()
                    }
                }
                .help(L("在浏览器中打开"))
                .accessibilityLabel(L("在浏览器中打开") + " " + payload)
            } else {
                row(symbol: "text.alignleft", title: payload, isLink: false)
            }
            Button {
                if let onCopy {
                    onCopy(payload)
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(payload, forType: .string)
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))
            .help(L("复制"))
            .accessibilityLabel(L("复制"))
        }
        .padding(8)
        .background(hovered ? Palette.controlHover : Palette.controlBg,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.line, lineWidth: 1))
        .onHover { hovered = $0 }
    }

    private func row(symbol: String, title: String, isLink: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 24, height: 24)
            if isLink {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.accent)
                    .underline(linkHovered)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            } else {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Hosting view that delivers the very first click directly to SwiftUI buttons
/// inside a non-activating floating panel without requiring an activation click first.
final class QRCodeHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// AppKit-backed scroll container used when many QR codes are detected at once.
/// Unlike SwiftUI's `ScrollView` (whose internal `PlatformGroupContainer` returns
/// `acceptsFirstMouse == false`), every view layer here accepts the first click.
private struct QRFirstMouseScrollView<Content: View>: NSViewRepresentable {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> FirstMouseScrollNSView<Content> {
        FirstMouseScrollNSView(rootView: content(), maxHeight: maxHeight)
    }

    func updateNSView(_ nsView: FirstMouseScrollNSView<Content>, context: Context) {
        nsView.maxHeight = maxHeight
        nsView.update(rootView: content())
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FirstMouseScrollNSView<Content>, context: Context) -> CGSize? {
        let width = proposal.width ?? (QRCodeResultLayout.width - 26)
        let height = nsView.preferredHeight(forWidth: width)
        return CGSize(width: width, height: height)
    }
}

private final class FirstMouseClipView: NSClipView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class FirstMouseScrollNSView<Content: View>: NSScrollView {
    var maxHeight: CGFloat
    private let hostingView: QRCodeHostingView<Content>

    init(rootView: Content, maxHeight: CGFloat) {
        self.maxHeight = maxHeight
        self.hostingView = QRCodeHostingView(rootView: rootView)
        super.init(frame: .zero)
        let clip = FirstMouseClipView()
        clip.drawsBackground = false
        contentView = clip
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        borderType = .noBorder
        documentView = hostingView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func update(rootView: Content) {
        hostingView.rootView = rootView
        syncDocumentSize()
        invalidateIntrinsicContentSize()
    }

    override func layout() {
        super.layout()
        syncDocumentSize()
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        hostingView.frame.size.width = width
        let fitting = hostingView.fittingSize
        return min(max(fitting.height, 44), maxHeight)
    }

    override var intrinsicContentSize: NSSize {
        let width = bounds.width > 0 ? bounds.width : (QRCodeResultLayout.width - 26)
        return NSSize(width: NSView.noIntrinsicMetric, height: preferredHeight(forWidth: width))
    }

    private func syncDocumentSize() {
        let width = contentSize.width > 0 ? contentSize.width : (QRCodeResultLayout.width - 26)
        hostingView.frame.size.width = width
        let fitting = hostingView.fittingSize
        let targetHeight = max(fitting.height, contentSize.height)
        if abs(hostingView.frame.width - width) > 0.5 || abs(hostingView.frame.height - targetHeight) > 0.5 {
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: targetHeight)
        }
    }
}

/// Native window-drag handle restricted to the header bar so clicks on payload
/// links, copy buttons, and the close button are never intercepted.
private struct QRPanelDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

final class QRCodeResultPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
