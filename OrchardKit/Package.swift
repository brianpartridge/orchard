// swift-tools-version: 6.4

import PackageDescription

// Every module uses Swift 6 mode, and a warning in our own code fails the build.
// Third-party packages keep their own settings.
let swiftSettings: [SwiftSetting] = [
  .swiftLanguageMode(.v6),
  .enableUpcomingFeature("ExistentialAny"),
  .treatAllWarnings(as: .error),
]

let package = Package(
  name: "OrchardKit",
  defaultLocalization: "en",
  platforms: [
    .iOS(.v27),
    .macOS(.v27),
  ],
  products: [
    .library(name: "AppletKit", targets: ["AppletKit"]),
    .library(name: "AppletRegistry", targets: ["AppletRegistry"]),
    .library(name: "ComfortZoneApplet", targets: ["ComfortZoneApplet"]),
    .library(name: "CounterApplet", targets: ["CounterApplet"]),
    .library(name: "DesignSystem", targets: ["DesignSystem"]),
    .library(name: "HomeKitBrowserApplet", targets: ["HomeKitBrowserApplet"]),
    .library(name: "HomeKitClient", targets: ["HomeKitClient"]),
    .library(name: "Platform", targets: ["Platform"]),
    // The dispatcher, a Mac tool. PearCore has no product, so the app cannot link it.
    .executable(name: "pear", targets: ["pear"]),
    .library(name: "QuotesApplet", targets: ["QuotesApplet"]),
    .library(name: "Shell", targets: ["Shell"]),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(
      url: "https://github.com/pointfreeco/swift-composable-architecture",
      from: "1.26.2",
      traits: ["ComposableArchitecture2Deprecations"]
    ),
    .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0"),
    .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.2"),
    .package(url: "https://github.com/pointfreeco/swift-sharing", from: "2.10.1"),
    .package(url: "https://github.com/pointfreeco/swift-url-routing", from: "0.7.0"),
  ],
  targets: [
    .target(
      name: "AppletKit",
      dependencies: [
        .product(name: "Dependencies", package: "swift-dependencies"),
        .product(name: "DependenciesMacros", package: "swift-dependencies"),
        .product(name: "URLRouting", package: "swift-url-routing"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "AppletKitTests",
      dependencies: [
        "AppletKit",
        .product(name: "SQLiteData", package: "sqlite-data"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "AppletRegistry",
      dependencies: [
        "AppletKit",
        "ComfortZoneApplet",
        "CounterApplet",
        "HomeKitBrowserApplet",
        "QuotesApplet",
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "AppletRegistryTests",
      dependencies: ["AppletRegistry"],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "ComfortZoneApplet",
      dependencies: [
        "AppletKit",
        "DesignSystem",
        "HomeKitClient",
        "Platform",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
        .product(name: "SQLiteData", package: "sqlite-data"),
        .product(name: "URLRouting", package: "swift-url-routing"),
      ],
      path: "Sources/Applets/ComfortZone",
      exclude: ["README.md"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "ComfortZoneAppletTests",
      dependencies: [
        "ComfortZoneApplet",
        "HomeKitClient",
        "OrchardTestSupport",
        "Platform",
        .product(name: "SQLiteData", package: "sqlite-data"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "CounterApplet",
      dependencies: [
        "AppletKit",
        "DesignSystem",
        "Platform",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
        .product(name: "SQLiteData", package: "sqlite-data"),
        .product(name: "URLRouting", package: "swift-url-routing"),
      ],
      path: "Sources/Applets/Counter",
      exclude: ["README.md"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "CounterAppletTests",
      dependencies: [
        "CounterApplet",
        "OrchardTestSupport",
        "Platform",
        .product(name: "SQLiteData", package: "sqlite-data"),
      ],
      swiftSettings: swiftSettings
    ),
    // SwiftUI only. It hides the differences between iOS, Mac Catalyst and macOS.
    .target(
      name: "DesignSystem",
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "DesignSystemTests",
      dependencies: ["DesignSystem"],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "HomeKitBrowserApplet",
      dependencies: [
        "AppletKit",
        "DesignSystem",
        "HomeKitClient",
        "Platform",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
        .product(name: "URLRouting", package: "swift-url-routing"),
      ],
      path: "Sources/Applets/HomeKitBrowser",
      exclude: ["README.md"],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HomeKitBrowserAppletTests",
      dependencies: [
        "AppletKit",
        "HomeKitBrowserApplet",
        "HomeKitClient",
        "Platform",
      ],
      swiftSettings: swiftSettings
    ),
    // HomeKit as Sendable values, for the HomeKit applets. A foundation module
    // beside Platform, and it depends on no other module here.
    .target(
      name: "HomeKitClient",
      dependencies: [
        .product(name: "Dependencies", package: "swift-dependencies"),
        .product(name: "DependenciesMacros", package: "swift-dependencies"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "HomeKitClientTests",
      dependencies: ["HomeKitClient"],
      swiftSettings: swiftSettings
    ),
    // Helpers for test targets only, so it has no product.
    .target(
      name: "OrchardTestSupport",
      dependencies: [
        .product(name: "SQLiteData", package: "sqlite-data")
      ],
      path: "Tests/OrchardTestSupport",
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "OrchardTestSupportTests",
      dependencies: [
        "OrchardTestSupport",
        .product(name: "SQLiteData", package: "sqlite-data"),
      ],
      swiftSettings: swiftSettings
    ),
    .executableTarget(
      name: "pear",
      dependencies: [
        "PearCore",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "PearCore",
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "PearCoreTests",
      dependencies: ["PearCore"],
      resources: [.copy("Fixtures")],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "Platform",
      dependencies: [
        "AppletKit",
        .product(name: "Dependencies", package: "swift-dependencies"),
        .product(name: "Sharing", package: "swift-sharing"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "PlatformTests",
      dependencies: [
        "OrchardTestSupport",
        "Platform",
        .product(name: "Sharing", package: "swift-sharing"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "QuotesApplet",
      dependencies: [
        "AppletKit",
        "DesignSystem",
        "Platform",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
        .product(name: "SQLiteData", package: "sqlite-data"),
        .product(name: "URLRouting", package: "swift-url-routing"),
      ],
      path: "Sources/Applets/Quotes",
      exclude: ["README.md"],
      resources: [.process("Resources")],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "QuotesAppletTests",
      dependencies: [
        "OrchardTestSupport",
        "Platform",
        "QuotesApplet",
        .product(name: "SQLiteData", package: "sqlite-data"),
      ],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "Shell",
      dependencies: [
        "AppletKit",
        "AppletRegistry",
        "DesignSystem",
        "Platform",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
      ],
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "ShellTests",
      dependencies: [
        "AppletKit",
        "OrchardTestSupport",
        "Platform",
        "Shell",
      ],
      swiftSettings: swiftSettings
    ),
  ]
)
