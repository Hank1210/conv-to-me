// swift-tools-version:5.10
import PackageDescription

let strict: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "ConvToMe",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ConvertEngine", targets: ["ConvertEngine"]),
        .executable(name: "ConvToMeApp", targets: ["ConvToMeApp"]),
    ],
    dependencies: [
        // Gemeinsames Fenster-Gerüst der to-me-Apps.
        // Lokal mitentwickeln: swift package edit to-me-kit --path ../to-me-kit
        .package(url: "https://github.com/Hank1210/to-me-kit.git", from: "1.0.1"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", .upToNextMinor(from: "0.9.0")),
    ],
    targets: [
        // Die gesamte Konvertierlogik, testbar und ohne Oberfläche.
        .target(name: "ConvertEngine", dependencies: [.product(name: "Markdown", package: "swift-markdown")], swiftSettings: strict),
        // SwiftUI-App, bleibt dünn.
        .executableTarget(name: "ConvToMeApp", dependencies: ["ConvertEngine", .product(name: "ToMeKit", package: "to-me-kit")], swiftSettings: strict),
        .testTarget(name: "ConvertEngineTests", dependencies: ["ConvertEngine"], swiftSettings: strict),
        .testTarget(name: "ConvToMeAppTests", dependencies: ["ConvToMeApp", "ConvertEngine", .product(name: "ToMeKit", package: "to-me-kit")], swiftSettings: strict),
    ]
)
