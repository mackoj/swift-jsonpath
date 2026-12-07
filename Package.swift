// swift-tools-version: 6.2
import PackageDescription

// The `Serialization` trait builds `JSONPathSerialization`, which bridges `JSONValue` and swift-serialization
// (https://github.com/swiftlang/swift-serialization), the successor to Codable: an experiment, off by default.
// swift-serialization needs Swift 6.4 and OS 27, and a manifest cannot see which traits are on, so
// `SWIFT_SERIALIZATION=1` declares the dependency, raises the floor to 27 and turns the trait on:
// `SWIFT_SERIALIZATION=1 swift test`. Without it the dependency is not declared at all: Swift 6.2's SwiftPM would
// fetch a dependency that only a disabled trait uses.
let serialization = Context.environment["SWIFT_SERIALIZATION"] == "1"

let package = Package(
    name: "swift-jsonpath",
    platforms: serialization
        ? [.macOS("27"), .iOS("27"), .tvOS("27"), .watchOS("27"), .visionOS("27")]
        : [
            .macOS(.v13),
            .iOS(.v16),
            .tvOS(.v16),
            .watchOS(.v9),
            .visionOS(.v1),
        ],
    products: [
        // JSONPath (RFC 9535 and Jayway dialects), an order-preserving JSON value / parser,
        // Codable bridging, JSON Pointer and mutations. Pure Swift: no Foundation.
        .library(name: "JSONPath", targets: ["JSONPath"]),
        // `JSONValue` for swift-serialization's `CommonEncodable` and `CommonDecodable`. Empty without the trait.
        .library(name: "JSONPathSerialization", targets: ["JSONPathSerialization"]),
    ],
    traits: [
        .trait(
            name: "Serialization",
            description:
                "Builds JSONPathSerialization against swift-serialization. Needs Swift 6.4 and OS 27: set SWIFT_SERIALIZATION=1."
        ),
        .default(enabledTraits: serialization ? ["Serialization"] : []),
    ],
    dependencies: serialization
        ? [.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.0.1"))] : [],
    targets: [
        .target(
            name: "JSONPath",
            swiftSettings: strictSettings,
            linkerSettings: [
                // `rounded()` / `squareRoot()` come from libm, which Foundation would otherwise pull in.
                .linkedLibrary("m", .when(platforms: [.linux, .android]))
            ]
        ),
        .target(
            name: "JSONPathSerialization",
            dependencies: ["JSONPath"] + newCodable,
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "JSONPathTests",
            dependencies: ["JSONPath", "JSONPathSerialization"] + newCodable,
            exclude: ["Fixtures"],
            swiftSettings: strictSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)

var newCodable: [Target.Dependency] {
    serialization
        ? [.product(name: "NewCodable", package: "swift-serialization", condition: .when(traits: ["Serialization"]))]
        : []
}

// Swift 6.2 is the floor: `strictMemorySafety()` (SE-0458) and `treatAllWarnings(as:)` (SE-0480) need it.
var strictSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .treatAllWarnings(as: .error),
    ]
}
