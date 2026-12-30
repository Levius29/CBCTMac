// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Guide", platforms: [.macOS(.v14)],
    products: [.library(name: "Guide", targets: ["Guide"])],
    dependencies: [.package(path: "../Core")],
    targets: [.target(name: "Guide", dependencies: [.product(name: "Core", package: "Core")]),
              .testTarget(name: "GuideTests", dependencies: ["Guide", .product(name: "Core", package: "Core")])])
