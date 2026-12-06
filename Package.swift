// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipBar",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "ClipBarCore", targets: ["ClipBarCore"]),
        .executable(name: "ClipBar", targets: ["ClipBar"])
    ],
    targets: [
        .target(
            name: "ClipBarCore",
            path: "Sources/ClipBarCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ImageIO"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .executableTarget(
            name: "ClipBar",
            dependencies: ["ClipBarCore"],
            path: "Sources/ClipBar"
        ),
        .testTarget(
            name: "ClipBarTests",
            dependencies: ["ClipBarCore"],
            path: "Tests/ClipBarTests"
        )
    ]
)
