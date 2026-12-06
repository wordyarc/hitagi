extension Config {
  public static let defaultTOML = String(
    decoding: PackageResources.hitagi_default_toml, as: UTF8.self)

  public static let templateTOML = String(
    decoding: PackageResources.hitagi_template_toml, as: UTF8.self)

  public static let defaultPreset = "hitagi"

  public static let builtInPresets = [
    "aerospace": String(decoding: PackageResources.aerospace_toml, as: UTF8.self),
    "dwm": String(decoding: PackageResources.dwm_toml, as: UTF8.self),
    "hitagi": String(decoding: PackageResources.hitagi_toml, as: UTF8.self),
    "hyprland": String(decoding: PackageResources.hyprland_toml, as: UTF8.self),
    "i3": String(decoding: PackageResources.i3_toml, as: UTF8.self),
    "niri": String(decoding: PackageResources.niri_toml, as: UTF8.self),
  ]

  public static let `default`: Config = {
    do {
      return try Config(toml: "")
    } catch {
      preconditionFailure("The built-in config is invalid: \(error)")
    }
  }()

  static let defaultSettings: Config = {
    do {
      return try Config(toml: defaultTOML, base: blank)
    } catch {
      preconditionFailure("hitagi.default.toml is invalid: \(error)")
    }
  }()

  static let blank = Config(
    innerGap: 0,
    outerGaps: .zero,
    layout: LayoutSettings(
      defaultKind: .tree,
      dwindle: LayoutSettings.Dwindle(placesNewWindowFirst: false),
      master: LayoutSettings.Master(
        position: nil, size: 0.5, count: 1, placesNewWindowInMaster: false),
      tree: LayoutSettings.Tree(orientation: nil, normalizes: false),
      scroll: LayoutSettings.Scroll(columnWidth: 0.5, presetColumnWidths: [0.5])
    ),
    workspaces: [],
    modes: [],
    windowRules: [],
    startupCommands: []
  )
}
