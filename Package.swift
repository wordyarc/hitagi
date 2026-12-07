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
    .target(
      name: "HitagiConfig",
      dependencies: ["HitagiCore"],
      resources: [
        .embedInCode("hitagi.default.toml"), .embedInCode("hitagi.template.toml"),
        .embedInCode("presets/aerospace.toml"), .embedInCode("presets/dwm.toml"),
        .embedInCode("presets/hitagi.toml"), .embedInCode("presets/hyprland.toml"),
        .embedInCode("presets/i3.toml"), .embedInCode("presets/niri.toml"),
      ]),
    .target(name: "HitagiIPC"),
    .target(name: "HitagiPlatform", dependencies: ["HitagiCore", "HitagiConfig", "HitagiIPC"]),
    .executableTarget(
      name: "HitagiApp", dependencies: ["HitagiCore", "HitagiConfig", "HitagiPlatform"],
      exclude: ["hitagi.icns"], resources: [.embedInCode("MenuBarIcon.svg")]),
    .executableTarget(name: "HitagiCLI", dependencies: ["HitagiIPC"]),
    .testTarget(name: "HitagiCoreTests", dependencies: ["HitagiCore", "HitagiConfig"]),
    .testTarget(name: "HitagiConfigTests", dependencies: ["HitagiConfig", "HitagiCore"]),
    .testTarget(
      name: "HitagiPlatformTests",
      dependencies: ["HitagiPlatform", "HitagiCore", "HitagiConfig", "HitagiIPC"]),
  ]
)
