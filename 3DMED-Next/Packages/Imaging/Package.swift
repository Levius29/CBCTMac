// swift-tools-version: 6.0
import PackageDescription
// DICOMCore viene dalla 3DMED corretta: legge DICOM compressi, cartelle e DICOMDIR.
let package = Package(name: "Imaging", platforms: [.macOS(.v14)],
    products: [.library(name: "Imaging", targets: ["Imaging"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "DICOMCore"),
        .target(name: "Imaging", dependencies: [.product(name: "Core", package: "Core"), "DICOMCore"]),
        .testTarget(name: "DICOMCoreTests", dependencies: ["DICOMCore"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5])
