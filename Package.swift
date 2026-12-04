// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BeanieKit",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "BeanieKit", targets: ["BeanieKit"]),
               .executable(name: "roundtable-live", targets: ["RoundtableLive"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "BeanieKitCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "BeanieKit", dependencies: ["BeanieKitCore"], path: "macOS/BeanieKit", resources: [.process("Resources")]),
        .executableTarget(name: "RoundtableLive", dependencies: ["BeanieKitCore"], path: "macOS/RoundtableLive"),
        .executableTarget(name: "GuardianTrash", path: "macOS/GuardianTrash"),
        .testTarget(name: "BeanieKitCoreTests", dependencies: ["BeanieKitCore"], path: "tests/BeanieKitCoreTests", resources: [.copy("Fixtures")])
    ]
)
