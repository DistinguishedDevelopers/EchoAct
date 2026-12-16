// swift-tools-version: 6.0
import PackageDescription

// Parakeet (FluidAudio) speech engine, built as a separate dynamic library that EchoAct downloads on demand
// so the main app does not have to ship FluidAudio.
let package = Package(
    name: "ParakeetPlugin",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ParakeetPlugin", type: .dynamic, targets: ["ParakeetPlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.13.4"),
    ],
    targets: [
        .target(
            name: "ParakeetPlugin",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        ),
    ]
)
