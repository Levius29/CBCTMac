// swift-tools-version: 5.9
import PackageDescription
let modules = ["Core", "Imaging", "Scene3D", "Implants", "Prosthetics", "Segmentation", "Registration", "Guide", "FaceScan"]
let package = Package(name: "3DMEDNext", platforms: [.macOS(.v14)], products: [.executable(name: "3DMEDNext", targets: ["ThreeDMedNext"])], dependencies: modules.map { .package(path: "Packages/" + $0) }, targets: [.executableTarget(name: "ThreeDMedNext", dependencies: modules.map { .product(name: $0, package: $0) }), .testTarget(name: "FoundationTests", dependencies: modules.map { .product(name: $0, package: $0) })])
