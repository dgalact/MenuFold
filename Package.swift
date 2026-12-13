// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MenuFold",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "MenuFold",
            path: "Sources/MenuFold"
        )
    ]
)
