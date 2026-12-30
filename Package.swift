// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Coda",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS("15.0"), .iOS("16.0"), .tvOS("26.0")],
    products: [
        .library(name: "CodaCore", targets: ["CodaCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.5"),
    ],
    targets: [
        .target(
            name: "CodaCore",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources_Coda",
            exclude: ["Resources"],
            resources: [
                .copy("Features/Home/QishuiModeIcons"),
                .copy("Core/Player/AutoMix/BeatNet"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
    ]
)
