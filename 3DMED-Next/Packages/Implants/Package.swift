// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Implants", platforms: [.macOS(.v14)],
    products: [.library(name: "Implants", targets: ["Implants"])],
    dependencies: [.package(path: "../Core")],
    targets: [.target(name: "Implants",
        dependencies: [.product(name: "Core", package: "Core")],
        resources: [.process("Resources")]),
        .testTarget(name: "ImplantsTests", dependencies: ["Implants", .product(name: "Core", package: "Core")])])
