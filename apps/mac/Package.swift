// swift-tools-version: 6.0
import PackageDescription

// SottoKit is pure Swift and builds and tests on Linux. SottoUI (SwiftUI) and the SottoApp
// executable (AppKit glue) only exist on macOS, so they are declared only there.
var products: [Product] = [.library(name: "SottoKit", targets: ["SottoKit"])]
var targets: [Target] = [
    .target(name: "SottoKit"),
    .testTarget(name: "SottoKitTests", dependencies: ["SottoKit"], resources: [.copy("Fixtures")]),
]

#if os(macOS)
targets += [
    .target(name: "SottoUI", dependencies: ["SottoKit"]),
]
#endif

let package = Package(
    name: "Sotto",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets
)
