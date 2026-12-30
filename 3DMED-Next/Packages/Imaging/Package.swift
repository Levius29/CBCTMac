// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Imaging", platforms: [.macOS(.v14)], products: [.library(name: "Imaging", targets: ["Imaging"])], dependencies: [.package(path: "../Core")], targets: [.target(name: "Imaging", dependencies: [.product(name: "Core", package: "Core")])])
