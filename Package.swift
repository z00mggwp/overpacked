// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "overpacked",
    products: [.executable(name: "overpacked", targets: ["overpacked"])],
    targets: [
        .target(name: "Checker"),
        .executableTarget(name: "overpacked", dependencies: ["Checker"]),
        .testTarget(name: "CheckerTests", dependencies: ["Checker"]),
    ]
)
