// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Segmentation", platforms: [.macOS(.v14)], products: [.library(name: "Segmentation", targets: ["Segmentation"])], dependencies: [.package(path: "../Core")], targets: [.target(name: "Segmentation", dependencies: [.product(name: "Core", package: "Core")]), .testTarget(name: "SegmentationTests", dependencies: ["Segmentation", .product(name: "Core", package: "Core")])])
