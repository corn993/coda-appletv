// swift-tools-version: 6.1
import PackageDescription

// 本地内置的 MelismaKit（仅保留歌词渲染所需的 MelismaModel / MelismaTTML / MelismaFormats / MelismaKit）。
// 上游：https://github.com/kmgcc/MelismaKit （AGPL-3.0-only）。
// 本副本为 tvOS 移植做了最小改动，见同目录 TVOS-PORTING.md。
let package = Package(
    name: "MelismaKit",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS("26.0")],
    products: [
        .library(name: "MelismaModel", targets: ["MelismaModel"]),
        .library(name: "MelismaFormats", targets: ["MelismaFormats"]),
        .library(name: "MelismaKit", targets: ["MelismaKit"]),
    ],
    targets: [
        .target(name: "MelismaModel", resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(name: "MelismaTTML", dependencies: ["MelismaModel"]),
        .target(
            name: "MelismaFormats",
            dependencies: ["MelismaModel", "MelismaTTML"],
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .target(
            name: "MelismaKit",
            dependencies: ["MelismaModel", "MelismaTTML"],
            resources: [.copy("Shaders"), .copy("PrivacyInfo.xcprivacy")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
