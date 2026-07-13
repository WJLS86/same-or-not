// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "是否一样",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SameOrNotCore", targets: ["SameOrNotCore"]),
        .executable(name: "是否一样", targets: ["SameOrNotApp"]),
        .executable(name: "SameOrNotSelfTest", targets: ["SameOrNotSelfTest"])
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            path: "Sources/CSQLite"
        ),
        .systemLibrary(
            name: "CArchive",
            path: "Sources/CArchive"
        ),
        .target(
            name: "SameOrNotCore",
            dependencies: ["CSQLite", "CArchive"],
            path: "Sources/SameOrNotCore"
        ),
        .executableTarget(
            name: "SameOrNotApp",
            dependencies: ["SameOrNotCore"],
            path: "Sources/SameOrNotApp"
        ),
        .executableTarget(
            name: "SameOrNotSelfTest",
            dependencies: ["SameOrNotCore"],
            path: "Tools/SelfTest"
        ),
        .testTarget(
            name: "SameOrNotCoreTests",
            dependencies: ["SameOrNotCore"],
            path: "Tests/SameOrNotCoreTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
