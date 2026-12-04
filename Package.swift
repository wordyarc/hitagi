// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "hitagi",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "hitagi", targets: ["HitagiApp"]),
    .executable(name: "hitagi-cli", targets: ["HitagiCLI"]),
  ],
  targets: [
    .target(name: "HitagiCore"),
    .target(name: "HitagiPlatform", dependencies: ["HitagiCore"]),
    .executableTarget(name: "HitagiApp", dependencies: ["HitagiCore", "HitagiPlatform"]),
    .executableTarget(name: "HitagiCLI"),
    .testTarget(name: "HitagiCoreTests", dependencies: ["HitagiCore"]),
  ]
)
