// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SwiftEpsonDriver",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "SwiftESCP2Core",
            targets: ["SwiftESCP2Core"]
        ),
        .executable(
            name: "rastertoescp-swift",
            targets: ["rastertoescp-swift"]
        ),
        .executable(
            name: "commandtoescp-swift",
            targets: ["commandtoescp-swift"]
        ),
        .executable(
            name: "swiftepson-cli",
            targets: ["swiftepson-cli"]
        ),
        .executable(
            name: "swiftepson-usb",
            targets: ["swiftepson-usb"]
        ),
        .library(
            name: "SwiftEpsonUSB",
            targets: ["SwiftEpsonUSB"]
        ),
        .executable(
            name: "SwiftEpsonUtility",
            targets: ["SwiftEpsonUtility"]
        )
    ],
    targets: [
        .systemLibrary(
            name: "CCups",
            path: "Sources/CCups"
        ),
        .target(
            name: "SwiftESCP2Core",
            path: "Sources/SwiftESCP2Core"
        ),
        .executableTarget(
            name: "rastertoescp-swift",
            dependencies: ["SwiftESCP2Core", "CCups"],
            path: "Sources/RasterToESCP",
            linkerSettings: [
                .linkedLibrary("cups"),
                .linkedLibrary("cupsimage")
            ]
        ),
        .executableTarget(
            name: "commandtoescp-swift",
            dependencies: ["SwiftESCP2Core", "CCups"],
            path: "Sources/CommandToESCP",
            linkerSettings: [
                .linkedLibrary("cups")
            ]
        ),
        .executableTarget(
            name: "swiftepson-cli",
            dependencies: ["SwiftESCP2Core", "CCups"],
            path: "Sources/SwiftEpsonCLI",
            linkerSettings: [
                .linkedLibrary("cups")
            ]
        ),
        .executableTarget(
            name: "swiftepson-usb",
            dependencies: ["SwiftEpsonUSB", "CUSBProbe"],
            path: "Sources/SwiftEpsonUSBBackend",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .testTarget(
            name: "SwiftESCP2CoreTests",
            dependencies: ["SwiftESCP2Core"],
            path: "Tests/SwiftESCP2CoreTests"
        ),
        .target(
            name: "CUSBProbe",
            path: "Sources/CUSBProbe",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .target(
            name: "SwiftEpsonUSB",
            dependencies: ["SwiftESCP2Core", "CCups", "CUSBProbe"],
            path: "Sources/SwiftEpsonUSB",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit"),
                .linkedLibrary("cups")
            ]
        ),
        .executableTarget(
            name: "SwiftEpsonUtility",
            dependencies: ["SwiftESCP2Core", "SwiftEpsonUSB"],
            path: "Sources/SwiftEpsonUtility"
        ),
        .testTarget(
            name: "SwiftEpsonUSBTests",
            dependencies: ["SwiftEpsonUSB", "SwiftESCP2Core"],
            path: "Tests/SwiftEpsonUSBTests"
        )
    ]
)
