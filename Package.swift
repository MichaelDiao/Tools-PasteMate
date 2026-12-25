// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PasteMate",
    platforms: [.macOS(.v12)],
    products: [.executable(name: "PasteMate", targets: ["PasteMate"])],
    targets: [
        .target(name: "PasteMateCore"),
        .executableTarget(name: "PasteMate", dependencies: ["PasteMateCore"], linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]),
        .testTarget(name: "PasteMateCoreTests", dependencies: ["PasteMateCore", "PasteMate"])
    ]
)
