public struct ConfigError: Error, Hashable, Sendable, CustomStringConvertible {
  public var line: Int
  public var column: Int
  public var message: String
  public var preset: String?

  public init(line: Int, column: Int, message: String, preset: String? = nil) {
    self.line = line
    self.column = column
    self.message = message
    self.preset = preset
  }

  init(_ message: String, at position: TOMLPosition) {
    self.init(line: position.line, column: position.column, message: message)
  }

  public var description: String {
    "\(line):\(column): \(message)" + (preset.map { " in preset '\($0)'" } ?? "")
  }
}

extension Config {
  public static let builtInPresets = [
    "aerospace": String(decoding: PackageResources.aerospace_toml, as: UTF8.self),
    "dwm": String(decoding: PackageResources.dwm_toml, as: UTF8.self),
  ]

  public init(toml text: String, presets: [String: String] = [:]) throws(ConfigError) {
    let root = try TOML.parse(text)
    var base = Config.default
    if let entry = root.entries.first(where: { $0.key == "preset" }) {
      let name = try entry.item.string("preset")
      guard let preset = presets[name] ?? Self.builtInPresets[name] else {
        let names = (Set(presets.keys).union(Self.builtInPresets.keys)).sorted()
        throw ConfigError(
          "Unknown preset '\(name)'; the presets are \(names.joined(separator: ", "))",
          at: entry.item.position)
      }
      do {
        var decoder = ConfigDecoder(config: base, allowsPreset: false)
        base = try decoder.decode(try TOML.parse(preset))
      } catch {
        var error = error
        error.preset = name
        throw error
      }
    }
    var decoder = ConfigDecoder(config: base, allowsPreset: true)
    self = try decoder.decode(root)
  }

  init(toml text: String, base: Config) throws(ConfigError) {
    var decoder = ConfigDecoder(config: base, allowsPreset: false)
    self = try decoder.decode(try TOML.parse(text))
  }
}

private struct ModeReference {
  var name: String
  var context: String
  var position: TOMLPosition
}

private struct ConfigDecoder {
  private var config: Config
  private let allowsPreset: Bool
  private var modeReferences: [ModeReference] = []

  init(config: Config, allowsPreset: Bool) {
    self.config = config
    self.allowsPreset = allowsPreset
  }

  mutating func decode(_ root: TOMLTable) throws(ConfigError) -> Config {
    for entry in root.entries {
      let item = entry.item
      let name = entry.key
      switch name {
      case "preset":
        guard allowsPreset else {
          throw ConfigError("Only your own file can set 'preset'", at: entry.position)
        }
      case "gaps":
        try gaps(item)
      case "startup-commands":
        config.startupCommands = try commands(item, name, allowsEmpty: true)
      case "layout":
        try layout(item)
      case "workspace":
        try workspaces(item)
      case "mode":
        try modes(item)
      case "rule":
        config.windowRules += try rules(item, name)
      default:
        throw ConfigError("Unknown key '\(name)'", at: entry.position)
      }
    }
    let modes = Set(config.modes.map(\.name))
    if let reference = modeReferences.first(where: { !modes.contains($0.name) }) {
      throw ConfigError(
        "Unknown mode '\(reference.name)' in '\(reference.context)'", at: reference.position)
    }
    return config
  }

  private mutating func gaps(_ item: TOMLItem) throws(ConfigError) {
    switch item.value {
    case .integer, .float:
      let gap = try item.length("gaps")
      config.innerGap = gap
      config.outerGaps = Insets(all: gap)
    case .table(let table):
      for entry in table.entries {
        switch entry.key {
        case "inner": config.innerGap = try entry.item.length("gaps.inner")
        case "outer": config.outerGaps = try outerGaps(entry.item)
        default: throw ConfigError("Unknown key 'gaps.\(entry.key)'", at: entry.position)
        }
      }
    default:
      throw ConfigError("'gaps' must be a number or a table of inner and outer", at: item.position)
    }
  }

  private func outerGaps(_ item: TOMLItem) throws(ConfigError) -> Insets {
    switch item.value {
    case .integer, .float:
      return Insets(all: try item.length("gaps.outer"))
    case .table(let table):
      var insets = config.outerGaps
      for entry in table.entries {
        let name = "gaps.outer.\(entry.key)"
        let side: WritableKeyPath<Insets, Double>
        switch entry.key {
        case "top": side = \.top
        case "left": side = \.left
        case "bottom": side = \.bottom
        case "right": side = \.right
        default: throw ConfigError("Unknown key '\(name)'", at: entry.position)
        }
        insets[keyPath: side] = try entry.item.length(name)
      }
      return insets
    default:
      throw ConfigError(
        "'gaps.outer' must be a number or a table of top, left, bottom and right",
        at: item.position)
    }
  }

  private mutating func layout(_ item: TOMLItem) throws(ConfigError) {
    for entry in try item.table("layout").entries {
      let name = "layout.\(entry.key)"
      switch entry.key {
      case "default":
        config.layout.defaultKind = try entry.item.layoutKind(name)
      case "dwindle":
        for field in try entry.item.table(name).entries {
          let key = "\(name).\(field.key)"
          switch field.key {
          case "new-window":
            config.layout.dwindle.placesNewWindowFirst = try field.item.choice(
              key, [("after", false), ("before", true)])
          default: throw ConfigError("Unknown key '\(key)'", at: field.position)
          }
        }
      case "master":
        for field in try entry.item.table(name).entries {
          let key = "\(name).\(field.key)"
          switch field.key {
          case "master-position":
            config.layout.master.position = try field.item.choice(
              key,
              [
                ("auto", nil), ("left", .left), ("right", .right), ("top", .top),
                ("bottom", .bottom),
              ])
          case "master-size":
            config.layout.master.size = try field.item.share(key)
          case "master-count":
            config.layout.master.count = try field.item.count(key)
          case "new-window":
            config.layout.master.placesNewWindowInMaster = try field.item.choice(
              key, [("stack", false), ("master", true)])
          default: throw ConfigError("Unknown key '\(key)'", at: field.position)
          }
        }
      case "tree":
        for field in try entry.item.table(name).entries {
          let key = "\(name).\(field.key)"
          switch field.key {
          case "orientation":
            config.layout.tree.orientation = try field.item.choice(
              key, [("auto", nil), ("horizontal", .horizontal), ("vertical", .vertical)])
          default: throw ConfigError("Unknown key '\(key)'", at: field.position)
          }
        }
      default:
        throw ConfigError("Unknown key '\(name)'", at: entry.position)
      }
    }
  }

  private mutating func workspaces(_ item: TOMLItem) throws(ConfigError) {
    for entry in try item.table("workspace").entries {
      guard !entry.key.isEmpty else {
        throw ConfigError("Workspace names must not be empty", at: entry.position)
      }
      let prefix = "workspace.\(entry.key)"
      var settings = config.settings(of: entry.key) ?? WorkspaceSettings(name: entry.key)
      for field in try entry.item.table(prefix).entries {
        let name = "\(prefix).\(field.key)"
        switch field.key {
        case "monitor": settings.monitor = try field.item.monitor(name)
        case "persistent": settings.isPersistent = try field.item.bool(name)
        case "layout": settings.layout = try field.item.layoutKind(name)
        default: throw ConfigError("Unknown key '\(name)'", at: field.position)
        }
      }
      if let index = config.workspaces.firstIndex(where: { $0.name == entry.key }) {
        config.workspaces[index] = settings
      } else {
        config.workspaces.append(settings)
      }
    }
  }

  private mutating func commands(_ item: TOMLItem, _ name: String, allowsEmpty: Bool)
    throws(ConfigError) -> [Command]
  {
    var commands: [Command] = []
    for (text, position) in try item.strings(name) {
      let parsed: [Command]
      do {
        parsed = try Command.parse(text)
      } catch {
        throw ConfigError("\(error) in '\(name)'", at: position)
      }
      for case .mode(let mode) in parsed {
        modeReferences.append(ModeReference(name: mode, context: name, position: position))
      }
      commands += parsed
    }
    guard allowsEmpty || !commands.isEmpty else {
      throw ConfigError("'\(name)' has no commands", at: item.position)
    }
    return commands
  }

  private mutating func modes(_ item: TOMLItem) throws(ConfigError) {
    for entry in try item.table("mode").entries {
      guard !entry.key.isEmpty else {
        throw ConfigError("Mode names must not be empty", at: entry.position)
      }
      let prefix = "mode.\(entry.key)"
      let table = try entry.item.table(prefix)
      var bindings = config.bindings(in: entry.key)
      if let clear = table.entries.first(where: { $0.key == "clear-bindings" }),
        try clear.item.bool("\(prefix).clear-bindings")
      {
        bindings = []
      }
      for field in table.entries where field.key != "clear-bindings" {
        guard field.key == "binding" else {
          throw ConfigError("Unknown key '\(prefix).\(field.key)'", at: field.position)
        }
        try merge(field.item, "\(prefix).binding", into: &bindings)
      }
      if let index = config.modes.firstIndex(where: { $0.name == entry.key }) {
        config.modes[index].bindings = bindings
      } else {
        config.modes.append(BindingMode(name: entry.key, bindings: bindings))
      }
    }
  }

  private mutating func merge(
    _ item: TOMLItem, _ name: String, into bindings: inout [Keybinding]
  ) throws(ConfigError) {
    var seen: Set<Hotkey> = []
    for entry in try item.table(name).entries {
      let hotkey: Hotkey
      do {
        hotkey = try Hotkey(parsing: entry.key)
      } catch {
        throw ConfigError(error.description, at: entry.position)
      }
      guard seen.insert(hotkey).inserted else {
        throw ConfigError(
          "Hotkey '\(hotkey)' is bound more than once in '\(name)'", at: entry.position)
      }
      if entry.item.value == .string("unbind") {
        bindings.removeAll { $0.hotkey == hotkey }
        continue
      }
      let binding = Keybinding(
        hotkey, try commands(entry.item, "\(name).\(entry.key)", allowsEmpty: false))
      if let index = bindings.firstIndex(where: { $0.hotkey == hotkey }) {
        bindings[index] = binding
      } else {
        bindings.append(binding)
      }
    }
  }

  private func rules(_ item: TOMLItem, _ name: String) throws(ConfigError) -> [WindowRule] {
    guard case .array(let elements) = item.value else {
      throw ConfigError("'\(name)' must be written as [[\(name)]] tables", at: item.position)
    }
    var rules: [WindowRule] = []
    for element in elements {
      var rule = WindowRule(actions: [])
      for entry in try element.table(name).entries {
        let field = "\(name).\(entry.key)"
        switch entry.key {
        case "bundle-id":
          rule.bundleID = try entry.item.string(field)
        case "app-name":
          rule.appName = try entry.item.string(field)
        case "title":
          let pattern = try entry.item.string(field)
          do {
            rule.titlePattern = try TitlePattern(pattern)
          } catch {
            throw ConfigError(
              "Invalid regular expression in '\(field)': \(error.localizedDescription)",
              at: entry.item.position)
          }
        case "subrole":
          rule.subrole = try entry.item.string(field)
        case "action":
          for (text, position) in try entry.item.strings(field) {
            rule.actions.append(try action(text, field, at: position))
          }
        default:
          throw ConfigError("Unknown key '\(field)'", at: entry.position)
        }
      }
      guard !rule.actions.isEmpty else {
        throw ConfigError("A rule needs an 'action'", at: element.position)
      }
      rules.append(rule)
    }
    return rules
  }

  private func action(_ text: String, _ name: String, at position: TOMLPosition)
    throws(ConfigError) -> WindowRule.Action
  {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    switch (words.first, words.count) {
    case ("float"?, 1): return .float
    case ("tile"?, 1): return .tile
    case ("ignore"?, 1): return .ignore
    case ("workspace"?, 2): return .moveToWorkspace(words[1])
    default:
      throw ConfigError(
        "Unknown action '\(text)' in '\(name)': expected float, tile, ignore or workspace <name>",
        at: position)
    }
  }
}

extension TOMLItem {
  fileprivate func length(_ name: String) throws(ConfigError) -> Double {
    let number: Double
    switch value {
    case .integer(let integer): number = Double(integer)
    case .float(let float) where float.isFinite: number = float
    default: throw ConfigError("'\(name)' must be a number", at: position)
    }
    guard number >= 0 else { throw ConfigError("'\(name)' must not be negative", at: position) }
    return number
  }

  fileprivate func share(_ name: String) throws(ConfigError) -> Double {
    if case .string(let text) = value, text.hasSuffix("%"),
      let percent = Double(text.dropLast()), (5...95).contains(percent)
    {
      return percent / 100
    }
    throw ConfigError(
      "'\(name)' must be a percentage from 5% to 95%, such as \"55%\"", at: position)
  }

  fileprivate func count(_ name: String) throws(ConfigError) -> Int {
    guard case .integer(let count) = value, count >= 1 else {
      throw ConfigError("'\(name)' must be a whole number from 1", at: position)
    }
    return count
  }

  fileprivate func layoutKind(_ name: String) throws(ConfigError) -> LayoutKind {
    try choice(name, LayoutKind.allCases.map { ($0.rawValue, $0) })
  }

  fileprivate func monitor(_ name: String) throws(ConfigError) -> MonitorPattern {
    switch value {
    case .integer(let index) where index >= 1:
      return .index(index)
    case .string(let text) where !text.isEmpty:
      return MonitorPattern(text)
    default:
      throw ConfigError(
        "'\(name)' must be \"main\", \"secondary\", a monitor name or a number from 1",
        at: position)
    }
  }

  fileprivate func bool(_ name: String) throws(ConfigError) -> Bool {
    guard case .boolean(let flag) = value else {
      throw ConfigError("'\(name)' must be true or false", at: position)
    }
    return flag
  }

  func string(_ name: String) throws(ConfigError) -> String {
    guard case .string(let text) = value else {
      throw ConfigError("'\(name)' must be a string", at: position)
    }
    return text
  }

  fileprivate func table(_ name: String) throws(ConfigError) -> TOMLTable {
    guard case .table(let table) = value else {
      throw ConfigError("'\(name)' must be a table", at: position)
    }
    return table
  }

  fileprivate func array(_ name: String) throws(ConfigError) -> [TOMLItem] {
    guard case .array(let items) = value else {
      throw ConfigError("'\(name)' must be an array", at: position)
    }
    return items
  }

  fileprivate func strings(_ name: String) throws(ConfigError) -> [(String, TOMLPosition)] {
    let message = "'\(name)' must be a string or an array of strings"
    switch value {
    case .string(let text):
      return [(text, position)]
    case .array(let items):
      var strings: [(String, TOMLPosition)] = []
      for item in items {
        guard case .string(let text) = item.value else {
          throw ConfigError(message, at: item.position)
        }
        strings.append((text, item.position))
      }
      return strings
    default:
      throw ConfigError(message, at: position)
    }
  }

  fileprivate func choice<Option>(_ name: String, _ options: [(String, Option)])
    throws(ConfigError) -> Option
  {
    if case .string(let text) = value, let option = options.first(where: { $0.0 == text }) {
      return option.1
    }
    let names = options.map { "\"\($0.0)\"" }.joined(separator: ", ")
    throw ConfigError("'\(name)' must be one of \(names)", at: position)
  }
}
