// swift-tools-version: 5.7
import PackageDescription

let package = Package(
name: "ClipDump",
platforms: [.macOS(.v12)],
products: [
.executable(name: "clipdump", targets: ["ClipDump"])
],
targets: [
        .executableTarget(
            name: "ClipDump",
            path: "scripts",
            exclude: ["build-app.sh"]
        )
    ]
)
