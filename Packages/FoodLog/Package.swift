// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FoodLog",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "FoodLog", targets: ["FoodLog"])],
    dependencies: [
        // Pinned to the same exact version as WhoopStore and project.yml, or SPM resolution fails.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "6.29.3"),
    ],
    targets: [
        .target(name: "FoodLog", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "FoodLogTests", dependencies: ["FoodLog"]),
    ]
)
