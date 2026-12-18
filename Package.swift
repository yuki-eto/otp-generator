// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OTPGenerator",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OTPGenerator", targets: ["OTPGenerator"]),
        .library(name: "OTPCore", targets: ["OTPCore"]),
    ],
    targets: [
        .target(name: "OTPCore"),
        .executableTarget(name: "OTPGenerator", dependencies: ["OTPCore"]),
        .testTarget(name: "OTPCoreTests", dependencies: ["OTPCore"]),
    ]
)
