// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Registration", platforms: [.macOS(.v14)], products: [.library(name: "Registration", targets: ["Registration"])], dependencies: [.package(path: "../Core")], targets: [.target(name: "Registration", dependencies: [.product(name: "Core", package: "Core")]), .testTarget(name:"RegistrationTests",dependencies:["Registration",.product(name:"Core",package:"Core")])])
