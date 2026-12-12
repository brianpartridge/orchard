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
    .library(name: "Shell", targets: ["Shell"]),
  ],
  targets: [
    .target(
      name: "AppletKit",
      swiftSettings: swiftSettings
    ),
    .testTarget(
      name: "AppletKitTests",
      dependencies: ["AppletKit"],
      swiftSettings: swiftSettings
    ),
    .target(
      name: "Shell",
      dependencies: ["AppletKit"],
      swiftSettings: swiftSettings
    ),
  ]
)
