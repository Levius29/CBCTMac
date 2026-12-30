// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Core", platforms: [.macOS(.v14)], products: [.library(name: "Core", targets: ["Core"])], dependencies: [], targets: [.target(name: "Core", dependencies: [])])
