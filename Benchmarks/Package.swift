// swift-tools-version: 6.4
import PackageDescription

// swift-jsonpath's benchmarks, on ordo-one/package-benchmark (https://www.swift.org/blog/benchmarks/). A separate
// package so the benchmark dependency and Foundation stay out of the library's dependency budget. Run from the
// repository root: `swift package --package-path Benchmarks benchmark`.
//
// `SWIFT_SERIALIZATION=1` adds the swift-serialization benchmarks, with swift-jsonpath's `Serialization` trait on:
// `SWIFT_SERIALIZATION=1 swift package --package-path Benchmarks benchmark`.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

let package = Package(
    name: "Benchmarks",
    platforms: [serialization ? .macOS("27") : .macOS(.v15)],
    dependencies: [
        .package(name: "swift-jsonpath", path: "..", traits: serialization ? ["Serialization"] : [.defaults]),
        .package(url: "https://github.com/ordo-one/package-benchmark.git", from: "1.38.0"),
    ]
        + (serialization
            ? [.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0"))]
            : []),
    targets: [
        .executableTarget(
            name: "JSONPathBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "JSONPath", package: "swift-jsonpath"),
            ]
                + (serialization
                    ? [
                        .product(name: "JSONPathSerialization", package: "swift-jsonpath"),
                        .product(name: "Serialization", package: "swift-serialization"),
                        .product(name: "SerializationJSON", package: "swift-serialization"),
                    ]
                    : []),
            path: "Benchmarks/JSONPathBenchmarks",
            // `SERIALIZATION`, not `canImport`: a module left in `.build` by an earlier run would satisfy it.
            swiftSettings: strictSettings
                + (serialization
                    ? [.define("SERIALIZATION"), .enableExperimentalFeature("Lifetimes")]
                    : []),
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "package-benchmark")
            ]
        ),
        // Reads two `benchmark --format markdown` outputs and prints each benchmark's p50 before and after.
        .executableTarget(name: "p50", path: "Tools/P50", swiftSettings: strictSettings),
        // Reads an exported Time Profiler table and prints the hottest functions (scripts/profile.sh).
        .executableTarget(name: "hotspots", path: "Tools/Hotspots", swiftSettings: strictSettings),
    ]
)

/// The library's settings (see the root `Package.swift`), applied to the benchmark and its tools.
var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
