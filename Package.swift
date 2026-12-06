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
    .target(
      name: "HitagiCore",
      resources: [
        .embedInCode("hitagi.default.toml"), .embedInCode("hitagi.template.toml"),
        .embedInCode("presets/aerospace.toml"), .embedInCode("presets/dwm.toml"),
        .embedInCode("presets/hitagi.toml"), .embedInCode("presets/hyprland.toml"),
        .embedInCode("presets/i3.toml"), .embedInCode("presets/niri.toml"),
      ]),
    .target(name: "HitagiIPC"),
    .target(name: "HitagiPlatform", dependencies: ["HitagiCore", "HitagiIPC"]),
    .executableTarget(name: "HitagiApp", dependencies: ["HitagiCore", "HitagiPlatform"]),
    .executableTarget(name: "HitagiCLI", dependencies: ["HitagiIPC"]),
    .testTarget(name: "HitagiCoreTests", dependencies: ["HitagiCore"]),
    .testTarget(
      name: "HitagiPlatformTests", dependencies: ["HitagiPlatform", "HitagiCore", "HitagiIPC"]),
  ]
)
