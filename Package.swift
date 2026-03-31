// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "NotchWallpaper",
    platforms: [.macOS(.v11)],
    products: [
        .executable(name: "notchwall", targets: ["NotchWallpaper"])
    ],
    targets: [
        .executableTarget(name: "NotchWallpaper")
    ]
)
