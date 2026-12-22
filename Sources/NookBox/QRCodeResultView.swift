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
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 28, height: 28)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text("识别到二维码")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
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

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(payloads.enumerated()), id: \.offset) { _, payload in
                        QRCodePayloadRow(payload: payload, onCopy: onCopy, onOpenLink: onOpenLink)
                    }
                }
            }
            .frame(maxHeight: QRCodeResultLayout.maxHeight - 80)
        }
        .padding(13)
        .frame(width: QRCodeResultLayout.width)
        .background { PorcelainBarBackground(cornerRadius: 12, shadowRadius: 14, shadowY: 5) }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onExitCommand(perform: onClose)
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
                    linkHovered = isHovering
                    if isHovering {
                        NSCursor.pointingHand.push()
                    } else {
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

final class QRCodeResultPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func sendEvent(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.type == .leftMouseDown,
              event.clickCount == 1,
              flags.intersection([.command, .control, .option]).isEmpty else {
            super.sendEvent(event)
            return
        }

        let startGlobal = ManualWindowDrag.globalLocation(of: event)
        var drag = ManualWindowDrag()
        var didStartDrag = false
        defer {
            if didStartDrag {
                drag.end()
                NSCursor.pop()
            }
        }

        while let next = nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            switch next.type {
            case .leftMouseDragged:
                let currentGlobal = ManualWindowDrag.globalLocation(of: next)
                let distance = hypot(currentGlobal.x - startGlobal.x, currentGlobal.y - startGlobal.y)
                if !didStartDrag && distance >= 3.5 {
                    didStartDrag = true
                    drag.begin(event, window: self)
                    NSCursor.closedHand.push()
                }
                if didStartDrag {
                    drag.drag(next, window: self, useVisibleFrame: true)
                }
            case .leftMouseUp:
                if !didStartDrag {
                    NSApp.postEvent(next, atStart: true)
                    super.sendEvent(event)
                }
                return
            default:
                break
            }
        }
    }
}
