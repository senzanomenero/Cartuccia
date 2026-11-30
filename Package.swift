// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Cartuccia",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Cartuccia", targets: ["Cartuccia"]),
        .executable(name: "cartuccia-cli", targets: ["cartuccia-cli"]),
        .library(name: "ADBKit", targets: ["ADBKit"]),
        .library(name: "CartucciaCore", targets: ["CartucciaCore"]),
    ],
    targets: [
        .target(name: "ADBKit"),
        .target(name: "CartucciaCore", dependencies: ["ADBKit"]),
        .executableTarget(name: "Cartuccia", dependencies: ["ADBKit", "CartucciaCore"]),
        .executableTarget(name: "cartuccia-cli", dependencies: ["ADBKit", "CartucciaCore"]),
        .testTarget(name: "CartucciaTests", dependencies: ["ADBKit", "CartucciaCore", "Cartuccia"]),
    ]
)
