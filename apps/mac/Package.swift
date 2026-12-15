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
products.append(.executable(name: "Sotto", targets: ["SottoApp"]))
targets += [
    .target(name: "SottoUI", dependencies: ["SottoKit"]),
    .executableTarget(
        name: "SottoApp",
        dependencies: ["SottoKit", "SottoUI"],
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("ApplicationServices"),
            .linkedFramework("AVFoundation"),
            .linkedFramework("Security"),
            .linkedFramework("ServiceManagement"),
            .linkedFramework("Speech"),
        ]),
]
#endif

let package = Package(
    name: "Sotto",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets
)
