// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sebastian",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Sebastian",
            path: "Sources/Sebastian"
        )
    ]
)
