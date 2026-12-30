// swift-tools-version: 6.4
import PackageDescription

// swift-jsonpath against other Swift JSON and JSONPath libraries, on package-benchmark. A package of its own so those
// libraries stay out of the library's dependency budget and out of `Benchmarks/`, whose numbers track the library
// across its own versions. Run from the repository root:
// `swift package --package-path Benchmarks/Comparison benchmark`.
let package = Package(
    name: "Comparison",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "swift-jsonpath", path: "../.."),
        .package(url: "https://github.com/ordo-one/package-benchmark.git", from: "1.38.0"),
        // Exact versions, so a run is repeatable; RBBJSON has no release tags.
        .package(url: "https://github.com/KittyMac/Sextant.git", exact: "0.4.41"),
        // Sextant takes its paths as `Hitch` strings.
        .package(url: "https://github.com/KittyMac/Hitch.git", from: "0.4.0"),
        .package(url: "https://github.com/g-mark/SwiftPath.git", exact: "1.0.0"),
        .package(url: "https://github.com/robb/RBBJSON.git", revision: "b6a8ac6f2cd8b043632dfcede71b5db5fc46913e"),
    ],
    targets: [
        .executableTarget(
            name: "ComparisonBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "JSONPath", package: "swift-jsonpath"),
                .product(name: "Sextant", package: "Sextant"),
                .product(name: "Hitch", package: "Hitch"),
                .product(name: "SwiftPath", package: "SwiftPath"),
                .product(name: "RBBJSON", package: "RBBJSON"),
            ],
            path: "Benchmarks/ComparisonBenchmarks",
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "package-benchmark")
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)
