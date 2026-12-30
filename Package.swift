// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoReview",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PhotoReview", targets: ["PhotoReview"])],
    targets: [
        .target(name: "ReviewCore"),
        .executableTarget(name: "PhotoReview", dependencies: ["ReviewCore"]),
        .testTarget(name: "ReviewCoreTests", dependencies: ["ReviewCore"])
    ]
)
