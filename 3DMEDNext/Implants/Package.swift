// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "NextImplants", platforms: [.macOS(.v14)],
 products: [.library(name: "Implants", targets: ["Implants"])],
 targets: [.target(name: "Implants", resources: [.process("Resources")]),
           .testTarget(name: "ImplantsTests", dependencies: ["Implants"])])
