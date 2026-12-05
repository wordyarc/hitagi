public struct ConfigError: Error, Hashable, Sendable, CustomStringConvertible {
  public var line: Int
  public var column: Int
  public var message: String

  public init(line: Int, column: Int, message: String) {
    self.line = line
    self.column = column
    self.message = message
  }

  init(_ message: String, at position: TOMLPosition) {
    self.init(line: position.line, column: position.column, message: message)
  }

  public var description: String { "\(line):\(column): \(message)" }
}

extension Config {
  public init(toml text: String) throws(ConfigError) {
    try self.init(toml: text, base: .default)
  }

  init(toml text: String, base: Config) throws(ConfigError) {
    var decoder = ConfigDecoder(config: base)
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
  private var modeReferences: [ModeReference] = []

  init(config: Config) {
    self.config = config
  }

  mutating func decode(_ root: TOMLTable) throws(ConfigError) -> Config {
    for entry in root.entries {
      let item = entry.item
      let name = entry.key
      switch name {
      case "inner-gap":
        config.innerGap = try item.length(name)
      case "outer-gaps":
        config.outerGaps = try outerGaps(item)
      case "default-orientation":
        config.defaultOrientation = try item.choice(
          name, [("auto", nil), ("horizontal", .horizontal), ("vertical", .vertical)])
      case "default-layout":
        config.defaultLayout = try item.choice(
          name, [("tiles", .tiles), ("accordion", .accordion)])
      case "accordion-padding":
        config.accordionPadding = try item.length(name)
      case "accordion-tab-height":
        config.accordionTabHeight = try item.length(name)
      case "min-tile-width":
        config.minTileWidth = try item.length(name)
      case "min-tile-height":
        config.minTileHeight = try item.length(name)
      case "flatten-single-child-containers":
        config.flattensSingleChildContainers = try item.bool(name)
      case "alternate-nested-orientation":
        config.alternatesNestedOrientation = try item.bool(name)
      case "focus-flash":
        config.flashesFocus = try item.bool(name)
      case "persistent-workspaces":
        config.persistentWorkspaces = try workspaceNames(item, name)
      case "startup-commands":
        config.startupCommands = try commands(item, name, allowsEmpty: true)
      case "workspace-to-monitor":
        config.workspaceAssignments = try assignments(item, name)
      case "mode":
        config.modes = try modes(item, name, at: entry.position)
      case "rule":
        config.windowRules = try rules(item, name)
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

  private func outerGaps(_ item: TOMLItem) throws(ConfigError) -> Insets {
    switch item.value {
    case .integer, .float:
      return Insets(all: try item.length("outer-gaps"))
    case .table(let table):
      var insets = config.outerGaps
      for entry in table.entries {
        let name = "outer-gaps.\(entry.key)"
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
        "'outer-gaps' must be a number or a table of top, left, bottom and right",
        at: item.position)
    }
  }

  private func workspaceNames(_ item: TOMLItem, _ name: String) throws(ConfigError) -> [String] {
    var names: [String] = []
    for element in try item.array(name) {
      switch element.value {
      case .string(let text) where !text.isEmpty:
        names.append(text)
      case .integer(let number) where number >= 0:
        names.append(String(number))
      default:
        throw ConfigError(
          "Workspace names in '\(name)' must be non-empty strings", at: element.position)
      }
    }
    return names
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

  private func assignments(_ item: TOMLItem, _ name: String) throws(ConfigError)
    -> [WorkspaceAssignment]
  {
    var assignments: [WorkspaceAssignment] = []
    for entry in try item.table(name).entries {
      guard !entry.key.isEmpty else {
        throw ConfigError("Workspace names must not be empty", at: entry.position)
      }
      let monitor: MonitorPattern
      switch entry.item.value {
      case .integer(let index) where index >= 1:
        monitor = .index(index)
      case .string(let text) where !text.isEmpty:
        monitor = MonitorPattern(text)
      default:
        throw ConfigError(
          "'\(name).\(entry.key)' must be \"main\", \"secondary\", a monitor name or a number from 1",
          at: entry.item.position)
      }
      assignments.append(WorkspaceAssignment(workspace: entry.key, monitor: monitor))
    }
    return assignments
  }

  private mutating func modes(_ item: TOMLItem, _ name: String, at position: TOMLPosition)
    throws(ConfigError) -> [BindingMode]
  {
    var modes: [BindingMode] = []
    for entry in try item.table(name).entries {
      guard !entry.key.isEmpty else {
        throw ConfigError("Mode names must not be empty", at: entry.position)
      }
      let modeName = "\(name).\(entry.key)"
      var bindings: [Keybinding] = []
      for field in try entry.item.table(modeName).entries {
        guard field.key == "binding" else {
          throw ConfigError("Unknown key '\(modeName).\(field.key)'", at: field.position)
        }
        bindings = try self.bindings(field.item, "\(modeName).binding")
      }
      modes.append(BindingMode(name: entry.key, bindings: bindings))
    }
    guard modes.contains(where: { $0.name == Config.mainMode }) else {
      throw ConfigError("Mode '\(Config.mainMode)' is not defined", at: position)
    }
    return modes
  }

  private mutating func bindings(_ item: TOMLItem, _ name: String) throws(ConfigError)
    -> [Keybinding]
  {
    var bindings: [Keybinding] = []
    for entry in try item.table(name).entries {
      let hotkey: Hotkey
      do {
        hotkey = try Hotkey(parsing: entry.key)
      } catch {
        throw ConfigError(error.description, at: entry.position)
      }
      guard !bindings.contains(where: { $0.hotkey == hotkey }) else {
        throw ConfigError(
          "Hotkey '\(hotkey)' is bound more than once in '\(name)'", at: entry.position)
      }
      let commands = try commands(entry.item, "\(name).\(entry.key)", allowsEmpty: false)
      bindings.append(Keybinding(hotkey, commands))
    }
    return bindings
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

  fileprivate func bool(_ name: String) throws(ConfigError) -> Bool {
    guard case .boolean(let flag) = value else {
      throw ConfigError("'\(name)' must be true or false", at: position)
    }
    return flag
  }

  fileprivate func string(_ name: String) throws(ConfigError) -> String {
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
