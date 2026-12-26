// swift-tools-version: 6.3

import PackageDescription

let package = Package(
  name: "facet",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "facet", targets: ["CLI"])],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.7.0"),
    .package(path: "../core"),
  ],
  targets: [
    .executableTarget(
      name: "CLI",
      dependencies: [
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "KagomePaths", package: "core"),
        .product(name: "KagomeCore", package: "core"),
        .product(name: "KagomeManifest", package: "core"),
        .product(name: "KagomeSkills", package: "core"),
        .product(name: "KagomeInstructions", package: "core"),
        .product(name: "KagomeUpdates", package: "core"),
        .product(name: "KagomeCredentials", package: "core"),
        .product(name: "KagomeUsage", package: "core"),
      ]),
    .testTarget(
      name: "CLITests",
      dependencies: [
        "CLI", .product(name: "KagomeManifest", package: "core"),
        .product(name: "KagomeCredentials", package: "core"),
        .product(name: "KagomeUsage", package: "core"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
