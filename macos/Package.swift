// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FastmarkMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Fastmark", targets: ["FastmarkApp"])
    ],
    targets: [
        .executableTarget(
            name: "FastmarkApp",
            path: "Sources/FastmarkApp",
            exclude: ["Resources"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
