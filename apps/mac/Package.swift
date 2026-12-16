// swift-tools-version: 6.0
import PackageDescription

// SottoKit is pure Swift and builds and tests on Linux. SottoUI (SwiftUI), the SottoApp executable
// (AppKit glue) and the vendored FluidAudio speech engine (CoreML, see Vendor/FluidAudio/VENDORED.md)
// only exist on macOS, so they are declared only there.
var products: [Product] = [.library(name: "SottoKit", targets: ["SottoKit"])]
var targets: [Target] = [
    .target(name: "SottoKit"),
    .testTarget(name: "SottoKitTests", dependencies: ["SottoKit"], resources: [.copy("Fixtures")]),
]

#if os(macOS)
products.append(.executable(name: "Sotto", targets: ["SottoApp"]))
targets += [
    // FluidAudio, trimmed to Parakeet TDT ASR, Silero VAD and model download (Apache-2.0).
    .target(name: "MachTaskSelfWrapper", path: "Vendor/FluidAudio/Sources/MachTaskSelfWrapper", publicHeadersPath: "include"),
    .target(
        name: "FluidAudio",
        dependencies: ["MachTaskSelfWrapper"],
        path: "Vendor/FluidAudio/Sources/FluidAudio"),
    .target(name: "SottoUI", dependencies: ["SottoKit"]),
    .executableTarget(
        name: "SottoApp",
        dependencies: ["SottoKit", "SottoUI", "FluidAudio"],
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
