extension Config {
  public static let defaultTOML = String(
    decoding: PackageResources.hitagi_default_toml, as: UTF8.self)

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
    defaultOrientation: nil,
    defaultLayout: .tiles,
    accordionPadding: 0,
    accordionTabHeight: 0,
    minTileWidth: 0,
    minTileHeight: 0,
    flattensSingleChildContainers: false,
    alternatesNestedOrientation: false,
    flashesFocus: false,
    persistentWorkspaces: [],
    workspaceAssignments: [],
    modes: [],
    windowRules: [],
    startupCommands: []
  )
}
