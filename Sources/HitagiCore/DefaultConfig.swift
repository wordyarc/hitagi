extension Config {
  public static let defaultTOML = String(
    decoding: PackageResources.hitagi_default_toml, as: UTF8.self)

  public static let templateTOML = String(
    decoding: PackageResources.hitagi_template_toml, as: UTF8.self)

  public static let `default`: Config = {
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
