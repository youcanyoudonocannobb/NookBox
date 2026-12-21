import AppKit
import Foundation

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let fileManager = FileManager.default
// Clear any stale files (for example leftover icon_48x48.png from older builds)
// so iconutil receives a strictly valid macOS .iconset directory.
if fileManager.fileExists(atPath: directory.path) {
    try fileManager.removeItem(at: directory)
}
try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = AffineTransform(scale: CGFloat(size) / 1024)
        (transform as NSAffineTransform).concat()

        BrandArtwork.drawAppIcon()

        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.representation(using: .png, properties: [:])!
        let suffix = scale == 2 ? "@2x" : ""
        try data.write(to: directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}

let destination = CommandLine.arguments.count > 2
    ? URL(fileURLWithPath: CommandLine.arguments[2])
    : directory.deletingPathExtension().appendingPathExtension("icns")

// Use Apple's iconutil so 16x16 / 32x32 slots are encoded as valid ARGB
// (`ic04` / `ic05`) rather than PNG bytes stuffed into legacy `icp4` / `icp5`
// chunks (which System Settings decodes as corrupted rainbow pixels).
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", directory.path, "-o", destination.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
