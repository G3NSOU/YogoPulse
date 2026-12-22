// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Yogo75Driver",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "YogoCore", targets: ["YogoCore"]),
        .library(name: "YogoHID", targets: ["YogoHID"]),
        .executable(name: "yogopulse-cli", targets: ["YogoCLI"]),
        .executable(name: "YogoPulse", targets: ["YogoControl"])
    ],
    targets: [
        .target(name: "YogoCore"),
        .target(name: "YogoHID", dependencies: ["YogoCore"]),
        .executableTarget(name: "YogoCLI", dependencies: ["YogoCore", "YogoHID"]),
        .executableTarget(name: "YogoControl", dependencies: ["YogoCore", "YogoHID"]),
        .testTarget(name: "YogoCoreTests", dependencies: ["YogoCore"]),
        .testTarget(name: "YogoHIDTests", dependencies: ["YogoCore", "YogoHID"])
    ],
    swiftLanguageModes: [.v6]
)
