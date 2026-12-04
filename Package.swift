// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MLXCreate",
    platforms: [.macOS("26.2")],
    products: [
        .library(name: "MCEngine", targets: ["MCEngine"]),
        .library(name: "MCFamilies", targets: ["MCFamilies"]),
        .library(name: "MCCatalog", targets: ["MCCatalog"]),
        .executable(name: "mc-catalog", targets: ["MCCatalogTool"]),
        .library(name: "MCLibrary", targets: ["MCLibrary"]),
        .library(name: "MCModels", targets: ["MCModels"]),
        .library(name: "MCGeneration", targets: ["MCGeneration"]),
        .library(name: "MCEnhancer", targets: ["MCEnhancer"]),
        .library(name: "MCAgent", targets: ["MCAgent"]),
        .library(name: "MCApp", targets: ["MCApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")
    ],
    targets: [
        .target(name: "MCEngine"),
        .target(name: "MCFamilies", resources: [.process("Resources")]),
        .target(name: "MCCatalog", dependencies: ["MCFamilies"]),
        .target(name: "MCModels", dependencies: ["MCCatalog", "MCFamilies", "MCLibrary"]),
        .target(name: "MCLibrary", dependencies: ["MCEngine", "MCFamilies", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "MCGeneration", dependencies: ["MCEngine", "MCCatalog", "MCFamilies", "MCLibrary"]),
        .target(name: "MCEnhancer", dependencies: ["MCEngine", "MCFamilies", "MCLibrary"], resources: [.copy("Resources/Packs")]),
        .target(
            name: "MCAgent",
            dependencies: ["MCEngine", "MCFamilies", "MCLibrary", "MCGeneration", "MCEnhancer"],
            resources: [.copy("Resources/Guides.json")]),
        .target(
            name: "MCApp",
            dependencies: ["MCGeneration", "MCEnhancer", "MCAgent", "MCEngine", "MCCatalog", "MCFamilies", "MCLibrary", "MCModels"]),
        .testTarget(name: "MCEngineTests", dependencies: ["MCEngine"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MCFamiliesTests", dependencies: ["MCFamilies"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MCCatalogTests", dependencies: ["MCCatalog", "MCFamilies"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MCModelsTests", dependencies: ["MCModels"], resources: [.copy("Fixtures")]),
        .executableTarget(name: "MCCatalogTool", dependencies: ["MCCatalog", "MCFamilies"]),
        .testTarget(
            name: "MCCatalogToolTests", dependencies: ["MCCatalogTool", "MCCatalog", "MCFamilies"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "MCLibraryTests", dependencies: ["MCLibrary", "MCEngine", "MCFamilies", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "MCGenerationTests", dependencies: ["MCGeneration", "MCFamilies"]),
        .testTarget(name: "MCEnhancerTests", dependencies: ["MCEnhancer", "MCEngine", "MCFamilies"]),
        .testTarget(
            name: "MCAgentTests", dependencies: ["MCAgent", "MCEngine", "MCFamilies", "MCLibrary", "MCGeneration", "MCEnhancer"]),
        .testTarget(name: "MCAppTests", dependencies: ["MCApp", "MCModels", "MCCatalog", "MCFamilies", "MCLibrary"]),
        .testTarget(
            name: "MCEngineContractTests", dependencies: ["MCEngine", "MCFamilies", "MCGeneration", "MCLibrary", "MCEnhancer"]),
    ],
    swiftLanguageModes: [.v6]
)
