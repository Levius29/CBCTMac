// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Prosthetics", platforms: [.macOS(.v14)],
    products: [.library(name: "Prosthetics", targets: ["Prosthetics"])],
    dependencies: [.package(path: "../Core")], targets: [
        .target(name: "Prosthetics", dependencies: [.product(name: "Core", package: "Core")], resources: [.process("Resources")]),
        .testTarget(name: "ProstheticsTests", dependencies: ["Prosthetics", .product(name: "Core", package: "Core")]),
        .testTarget(name: "BarPlanningTests", dependencies: ["Prosthetics", .product(name: "Core", package: "Core")])
    ])
