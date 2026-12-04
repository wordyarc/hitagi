// swift-tools-version: 6.2
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
  .target(name: "HitagiCore"),
  .testTarget(name: "HitagiCoreTests", dependencies: ["HitagiCore"]),
]

#if os(macOS)
  products += [
    .executable(name: "hitagi", targets: ["HitagiApp"]),
    .executable(name: "hitagi-cli", targets: ["HitagiCLI"]),
  ]
  targets += [
    .target(name: "HitagiPlatform", dependencies: ["HitagiCore"]),
    .executableTarget(name: "HitagiApp", dependencies: ["HitagiCore", "HitagiPlatform"]),
    .executableTarget(name: "HitagiCLI"),
  ]
#endif

let package = Package(
  name: "hitagi",
  platforms: [.macOS(.v15)],
  products: products,
  targets: targets
)
