// swift-tools-version: 6.4
import PackageDescription

// swift-jsonpath's mechanical rules (CODING_STANDARDS.md, CONSTRAINTS.md) as tests, written with swift-llm-check.
// Test-only and macOS-only, so the library never builds it and its Linux support is unaffected.
// Run from the repository root: `swift test --package-path Architecture`.
let package = Package(
    name: "Architecture",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/mackoj/swift-llm-check.git", from: "0.5.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "601.0.0"..<"700.0.0"),
    ],
    targets: [
        .testTarget(
            name: "ArchitectureTests",
            dependencies: [
                .product(name: "LLMCheck", package: "swift-llm-check"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
            ],
            swiftSettings: strictSettings
        )
    ]
)

/// The library's settings (see the root `Package.swift`), applied to the rules too.
var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
