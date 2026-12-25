// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LimpiaMacNeo",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "LimpiaMacNeo", targets: ["LimpiaMacNeo"])
    ],
    targets: [
        .executableTarget(
            name: "LimpiaMacNeo",
            path: "Sources/LimpiaMacNeo"
        ),
        .testTarget(
            name: "LimpiaMacNeoTests",
            dependencies: ["LimpiaMacNeo"],
            path: "Tests/LimpiaMacNeoTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
