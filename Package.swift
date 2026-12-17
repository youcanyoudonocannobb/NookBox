// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NookBox",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "NookBox", targets: ["NookBox"])],
    targets: [
        .executableTarget(name: "NookBox")
    ],
    swiftLanguageModes: [.v5]
)
