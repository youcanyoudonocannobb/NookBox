import AVFoundation
import AVKit
import AppKit
import SwiftUI

/// Hover preview card for a clipboard row: full text, image, animated GIF or
/// muted looping video.
struct ClipboardEntryPreview: View {
    let entry: ClipboardEntry
    let preview: ClipboardPreviewData
    let onHoverChange: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            previewContent
        }
        .padding(14)
        .frame(width: 420, alignment: .leading)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .onHover { onHoverChange($0) }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: entry.kind.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.accent)
            Text(entry.kind.title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Palette.accent)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .help(L("置顶"))
            }
            Spacer(minLength: 8)
            if entry.kind == .text, let fullText = preview.text {
                Text("\(fullText.count) \(L("字符"))")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Palette.muted)
            }
            Text(entry.createdAt.formatted(.dateTime.month().day().hour().minute()))
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch entry.kind {
        case .text:
            if let fullText = preview.text, !fullText.isEmpty {
                if fullText.count <= 180 {
                    Text(fullText)
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        Text(fullText)
                            .font(.system(size: 12.5))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                    .frame(height: 300)
                }
            } else {
                unavailable
            }
        case .image:
            if let image = preview.image {
                mediaFrame(image)
            } else {
                unavailable
            }
        case .gif:
            if let gifImage = preview.image {
                ClipboardGIFPreview(image: gifImage)
                    .frame(width: fittedSize(gifImage).width, height: fittedSize(gifImage).height)
                    .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                unavailable
            }
        case .video:
            if let mediaURL = preview.mediaURL {
                VStack(alignment: .leading, spacing: 7) {
                    ClipboardVideoPreview(url: mediaURL)
                        .frame(width: 392, height: 220)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
                    HStack(spacing: 6) {
                        Text(entry.summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        Label(L("静音循环预览"), systemImage: "speaker.slash")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                    }
                }
            } else {
                unavailable
            }
        default:
            Text(entry.summary)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var unavailable: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.kind.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.muted)
            Text(entry.summary.isEmpty ? L("预览不可用") : entry.summary)
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mediaFrame(_ image: NSImage) -> some View {
        let size = fittedSize(image)
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size.width, height: size.height)
            .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private func fittedSize(_ image: NSImage, maxWidth: CGFloat = 392, maxHeight: CGFloat = 300) -> CGSize {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return CGSize(width: 240, height: 160) }
        let scale = min(maxWidth / size.width, maxHeight / size.height, 2)
        return CGSize(width: max(1, (size.width * scale).rounded()),
                      height: max(1, (size.height * scale).rounded()))
    }
}

private struct ClipboardGIFPreview: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> GIFPreviewView {
        let view = GIFPreviewView()
        view.setImage(image)
        return view
    }

    func updateNSView(_ view: GIFPreviewView, context: Context) {
        view.setImage(image)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GIFPreviewView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// NSImageView's intrinsic GIF size can escape SwiftUI's proposed frame; a
/// clipping container keeps the animated image inside the preview card.
private final class GIFPreviewView: NSView {
    private let imageView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.animates = true
        imageView.isEditable = false
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    override func layout() {
        super.layout()
        imageView.frame = bounds
    }

    func setImage(_ image: NSImage) {
        if imageView.image !== image { imageView.image = image }
        imageView.animates = true
        needsLayout = true
    }
}

private struct ClipboardVideoPreview: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var url: URL?
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?

        func stop() {
            player?.pause()
            player = nil
            looper = nil
            url = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        view.showsFrameSteppingButtons = false
        view.showsSharingServiceButton = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.stop()
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        context.coordinator.looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
        player.play()
        context.coordinator.player = player
        context.coordinator.url = url
        view.player = player
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.stop()
        view.player = nil
    }
}
