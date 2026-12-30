// swift-tools-version: 6.4
import PackageDescription

// A package that depends on swift-jsonpath the way an app does: no `@testable`, only the public API of the
// `JSONPath` product. It depends on the checkout around it; set `SWIFT_JSONPATH_VERSION` to a tag (for example
// `1.0.0-rc.1`) to test that release from GitHub instead.
let jsonpath: Package.Dependency =
    if let version = Context.environment["SWIFT_JSONPATH_VERSION"] {
        .package(url: "https://github.com/mackoj/swift-jsonpath", exact: Version(stringLiteral: version))
    } else {
        .package(name: "swift-jsonpath", path: "..")
    }

let package = Package(
    name: "Consumer",
    dependencies: [jsonpath],
    targets: [
        .testTarget(
            name: "ConsumerTests",
            dependencies: [.product(name: "JSONPath", package: "swift-jsonpath")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        )
    ],
    swiftLanguageModes: [.v6]
)
