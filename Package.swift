// swift-tools-version: 6.3

import PackageDescription

let package = Package(
  name: "cli",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "agents", targets: ["CLI"])],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.7.0"),
    .package(
      url: "https://github.com/agents-tools/agents-core.git",
      revision: "4f881dacb73102f5e8e074f4a03eb62674489200"),
  ],
  targets: [
    .executableTarget(
      name: "CLI",
      dependencies: [
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "AgentsCore", package: "agents-core"),
        .product(name: "AgentsManifest", package: "agents-core"),
        .product(name: "AgentsSkills", package: "agents-core"),
        .product(name: "AgentsInstructions", package: "agents-core"),
        .product(name: "AgentsUpdates", package: "agents-core"),
        .product(name: "AgentsCredentials", package: "agents-core"),
        .product(name: "AgentsUsage", package: "agents-core"),
      ]),
    .testTarget(
      name: "CLITests",
      dependencies: [
        "CLI", .product(name: "AgentsManifest", package: "agents-core"),
        .product(name: "AgentsCredentials", package: "agents-core"),
        .product(name: "AgentsUsage", package: "agents-core"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
