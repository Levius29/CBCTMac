// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Scene3D", platforms: [.macOS(.v14)], products: [.library(name: "Scene3D", targets: ["Scene3D"])], dependencies: [.package(path: "../Core")], targets: [.target(name: "Scene3D", dependencies: [.product(name: "Core", package: "Core")])])
