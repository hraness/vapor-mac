// swift-tools-version: 6.0
import PackageDescription

var dependencies: [Package.Dependency] = []
var products: [Product] = [
    .library(name: "VaporMacCore", targets: ["VaporMacCore"]),
]
var targets: [Target] = [
    .target(name: "VaporMacCore"),
    .testTarget(
        name: "VaporMacCoreTests",
        dependencies: ["VaporMacCore"],
        resources: [.copy("Fixtures")]
    ),
]

#if os(macOS)
dependencies.append(.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.6.4"))
products.append(.library(name: "VaporUI", targets: ["VaporUI"]))
products.append(.executable(name: "Vapor", targets: ["VaporApp"]))
targets.append(
    .target(
        name: "VaporUI",
        dependencies: ["VaporMacCore"]
    )
)
targets.append(
    .executableTarget(
        name: "VaporApp",
        dependencies: [
            "VaporMacCore",
            "VaporUI",
            .product(name: "Sparkle", package: "Sparkle"),
        ],
        exclude: [
            "Resources/AppIcon.svg",
            "Resources/MenuBarIcon.svg",
            "Resources/vapor-mark.svg",
        ],
        resources: [
            .copy("Resources/AppIcon.icns"),
            .copy("Resources/MenuBarIcon.png"),
            .copy("Resources/MenuBarIcon@2x.png"),
            .copy("Resources/Fonts"),
        ]
    )
)
targets.append(.testTarget(name: "VaporAppTests", dependencies: ["VaporApp"]))
#endif

let package = Package(
    name: "VaporMac",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: products,
    dependencies: dependencies,
    targets: targets
)
