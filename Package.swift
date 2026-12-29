// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "KeyShield",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "KeyShieldCore", targets: ["KeyShieldCore"]),
        .executable(name: "KeyShield", targets: ["KeyShieldApp"]),
        .executable(name: "KeyShieldCoreSelfTest", targets: ["KeyShieldCoreSelfTest"])
    ],
    targets: [
        .target(
            name: "KeyShieldCore",
            path: "Sources/KeyShieldCore",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "KeyShieldApp",
            dependencies: ["KeyShieldCore"],
            path: "Sources/KeyShieldApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .executableTarget(
            name: "KeyShieldCoreSelfTest",
            dependencies: ["KeyShieldCore"],
            path: "Sources/KeyShieldCoreSelfTest"
        )
    ]
)
