// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "MiniKeyboard",
  platforms: [
    .macOS(.v13)
  ],
  products: [
    .library(name: "MiniKeyboardKit", targets: ["MiniKeyboardKit"]),
    .executable(name: "MiniKeyboardMapper", targets: ["MiniKeyboardMapper"]),
  ],
  targets: [
    .target(
      name: "MiniKeyboardKit",
      linkerSettings: [
        .linkedFramework("IOKit")
      ]
    ),
    .executableTarget(
      name: "MiniKeyboardMapper",
      dependencies: ["MiniKeyboardKit"]
    ),
    .testTarget(
      name: "MiniKeyboardKitTests",
      dependencies: ["MiniKeyboardKit"]
    ),
  ],
  swiftLanguageModes: [.v5]
)
