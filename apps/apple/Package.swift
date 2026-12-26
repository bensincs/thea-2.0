// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Thea",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "TheaKit", targets: ["TheaKit"]), .executable(name: "Thea", targets: ["Thea"]), .executable(name: "TheaCamera", targets: ["TheaCamera"]), .executable(name: "TheaProbe", targets: ["TheaProbe"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
    targets: [
        .binaryTarget(
            name: "WebRTC",
            url: "https://github.com/stasel/WebRTC/releases/download/159.0.0/WebRTC-M159.xcframework.zip",
            checksum: "34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7"
        ),
        // Tailscale, built from packages/tailnet by tailnet.sh.
        .binaryTarget(name: "TheaNet", path: "Frameworks/TheaNet.xcframework"),
        .target(name: "TheaAudio", dependencies: ["WebRTC"]),
        // How Thea looks and moves, shared by the app and the camera.
        .target(name: "TheaFigure"),
        .target(name: "TheaKit", dependencies: ["WebRTC", "TheaNet", .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])), .target(name: "TheaAudio", condition: .when(platforms: [.macOS])), "TheaFigure"],
                linkerSettings: [.linkedLibrary("resolv"), .linkedFramework("Security"), .linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation"), .linkedFramework("IOKit", .when(platforms: [.macOS]))]),
        .executableTarget(name: "Thea", dependencies: ["TheaKit"], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"], .when(platforms: [.macOS]))]),
        // Signed and bundled by build.sh as a camera system extension.
        .executableTarget(name: "TheaCamera", dependencies: ["TheaFigure"]),
        // Synthetic microphone for live checks; never linked into the app.
        .target(name: "ProbeAudio", dependencies: ["WebRTC"]),
        // Films and checks, written densely: older compilers need more room to work it out.
        .executableTarget(name: "TheaProbe", dependencies: ["TheaKit", "TheaFigure", "ProbeAudio"], swiftSettings: [.unsafeFlags(["-Xfrontend", "-solver-scope-threshold=50000000", "-Xfrontend", "-solver-memory-threshold=4000000000"])]),
        .testTarget(name: "TheaKitTests", dependencies: ["TheaKit", "TheaAudio", "TheaFigure"]),
    ]
)
