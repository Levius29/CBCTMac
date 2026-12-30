// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FaceScan", platforms: [.macOS(.v14)],
    products: [.library(name: "FaceScan", targets: ["FaceScan"])],
    dependencies: [.package(path: "../Core")],
    targets: [.target(name: "FaceScan", dependencies: [.product(name: "Core", package: "Core")]),
              .testTarget(name: "FaceScanTests", dependencies: ["FaceScan", .product(name: "Core", package: "Core")])])
