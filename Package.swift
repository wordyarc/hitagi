// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
  .target(name: "HitagiCore"),
  .testTarget(name: "HitagiCoreTests", dependencies: ["HitagiCore"]),
]

#if os(macOS)
  targets += [
    .target(name: "HitagiPlatform", dependencies: ["HitagiCore"]),
    .executableTarget(name: "hitagi", dependencies: ["HitagiCore", "HitagiPlatform"]),
    .executableTarget(name: "hitagi-cli"),
  ]
#endif

let package = Package(
  name: "hitagi",
  platforms: [.macOS(.v15)],
  targets: targets
)
