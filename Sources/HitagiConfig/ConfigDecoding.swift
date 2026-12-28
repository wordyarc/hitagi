import Foundation
import HitagiCore

public struct ConfigDecodingError: Error, Hashable, Sendable, CustomStringConvertible {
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

public struct DecodedConfig: Sendable {
  public let config: Config
  public let errors: [ConfigDecodingError]
  public let preset: String
  let changes: ConfigChanges

  public func renderChanges(fileName: String) -> String {
    changes.render(fileName: fileName, preset: preset, defaults: Self.defaultValues)
  }

  private static let defaultValues: [[String]: String] = {
    var decoder = ConfigDecoder(config: .blank)
    do {
      decoder.decode(try TOML.parse(Config.defaultTOML), from: .defaults)
    } catch {
      preconditionFailure("hitagi.default.toml is invalid: \(error)")
    }
    var values = decoder.changes.values
    values[["preset"]] = TOMLValue.string(Config.defaultPreset).rendered
    return values
  }()
}

extension Config {
  public static func decode(toml text: String, presets: [String: String] = [:])
    throws(ConfigDecodingError) -> DecodedConfig
  {
    let root = try TOML.parse(text)
    var decoder = ConfigDecoder(config: .defaultSettings)
    decoder.applyPreset(root.entries.first { $0.key == "preset" }, presets: presets)
    decoder.decode(root, from: .file)
    return DecodedConfig(
      config: decoder.config, errors: decoder.errors, preset: decoder.preset,
      changes: decoder.changes)
  }

  init(toml text: String, presets: [String: String] = [:]) throws(ConfigDecodingError) {
    let decoded = try Config.decode(toml: text, presets: presets)
    if let error = decoded.errors.first { throw error }
    self = decoded.config
  }

  init(toml text: String, base: Config) throws(ConfigDecodingError) {
    var decoder = ConfigDecoder(config: base)
    decoder.decode(try TOML.parse(text), from: nil)
    if let error = decoder.errors.first { throw error }
    self = decoder.config
  }
}

private struct ConfigDecoder {
  private(set) var config: Config
  private(set) var errors: [ConfigDecodingError] = []
  private(set) var changes = ConfigChanges()
  private(set) var preset = Config.defaultPreset
  private var origin: ConfigChanges.Origin?
  private var knownModes: Set<ModeName> = []

  init(config: Config) {
    self.config = config
  }

  mutating func applyPreset(_ entry: TOMLTable.Entry?, presets: [String: String]) {
    var failedText: String?
    if let entry {
      do throws(ConfigDecodingError) {
        let name = try entry.item.string("preset")
        guard let text = presets[name] ?? Config.builtInPresets[name] else {
          let names = Set(presets.keys).union(Config.builtInPresets.keys).sorted()
          throw ConfigDecodingError(
            "Unknown preset '\(name)'; the presets are \(names.joined(separator: ", "))",
            at: entry.item.position)
        }
        if let table = parse(text, ofPreset: name) {
          changes.set(["preset"], to: entry.item.value.rendered, from: .file)
          apply(table, ofPreset: name)
          return
        }
        failedText = text
      } catch {
        errors.append(error)
      }
    }
    let name = Config.defaultPreset
    for text in [presets[name], Config.builtInPresets[name]] {
      if let text, text != failedText, let table = parse(text, ofPreset: name) {
        apply(table, ofPreset: name)
        return
      }
    }
  }

  private mutating func parse(_ text: String, ofPreset name: String) -> TOMLTable? {
    do throws(ConfigDecodingError) {
      return try TOML.parse(text)
    } catch {
      var error = error
      error.preset = name
      errors.append(error)
      return nil
    }
  }

  private mutating func apply(_ table: TOMLTable, ofPreset name: String) {
    decode(table, from: .preset(name))
    preset = name
  }

  mutating func decode(_ root: TOMLTable, from origin: ConfigChanges.Origin?) {
    self.origin = origin
    knownModes = Set(config.modes.map(\.name))
    if case .table(let modes) = root["mode"]?.value {
      knownModes.formUnion(modes.entries.map { ModeName(rawValue: $0.key) })
    }
    for entry in root.entries {
      do throws(ConfigDecodingError) {
        try decode(entry)
      } catch {
        report(error)
      }
    }
  }

  private mutating func report(_ error: ConfigDecodingError) {
    var error = error
    if case .preset(let name) = origin {
      error.preset = name
    }
    errors.append(error)
  }

  private mutating func record(_ path: [String], _ item: TOMLItem) {
    record(path, item.value.rendered)
  }

  private mutating func record(_ path: [String], _ value: String) {
    guard let origin else { return }
    changes.set(path, to: value, from: origin)
  }

  private mutating func decode(_ entry: TOMLTable.Entry) throws(ConfigDecodingError) {
    let item = entry.item
    switch entry.key {
    case "preset":
      guard origin == .file else {
        throw ConfigDecodingError("Only your own file can set 'preset'", at: entry.position)
      }
    case "gaps":
      try gaps(item)
    case "startup-commands":
      config.startupCommands = try commands(item, "startup-commands", allowsEmpty: true)
      record(["startup-commands"], item)
    case "menu-bar":
      try menuBar(item)
    case "layout":
      try layout(item)
    case "workspace":
      try workspaces(item)
    case "mode":
      try modes(item)
    case "rule":
      try rules(item)
    default:
      throw ConfigDecodingError("Unknown key '\(entry.key)'", at: entry.position)
    }
  }

  private mutating func gaps(_ item: TOMLItem) throws(ConfigDecodingError) {
    switch item.value {
    case .integer, .float:
      let gap = try item.length("gaps")
      config.innerGap = gap
      config.outerGaps = Insets(all: gap)
      record(["gaps", "inner"], gap.rendered)
      record(["gaps", "outer"], config.outerGaps.rendered)
    case .table(let table):
      for entry in table.entries {
        do throws(ConfigDecodingError) {
          switch entry.key {
          case "inner":
            config.innerGap = try entry.item.length("gaps.inner")
            record(["gaps", "inner"], config.innerGap.rendered)
          case "outer":
            try outerGaps(entry.item)
            record(["gaps", "outer"], config.outerGaps.rendered)
          default:
            throw ConfigDecodingError("Unknown key 'gaps.\(entry.key)'", at: entry.position)
          }
        } catch {
          report(error)
        }
      }
    default:
      throw ConfigDecodingError(
        "'gaps' must be a number or a table of inner and outer", at: item.position)
    }
  }

  private mutating func outerGaps(_ item: TOMLItem) throws(ConfigDecodingError) {
    switch item.value {
    case .integer, .float:
      config.outerGaps = Insets(all: try item.length("gaps.outer"))
    case .table(let table):
      for entry in table.entries {
        do throws(ConfigDecodingError) {
          let name = "gaps.outer.\(entry.key)"
          let side: WritableKeyPath<Insets, Double>
          switch entry.key {
          case "top": side = \.top
          case "left": side = \.left
          case "bottom": side = \.bottom
          case "right": side = \.right
          default: throw ConfigDecodingError("Unknown key '\(name)'", at: entry.position)
          }
          config.outerGaps[keyPath: side] = try entry.item.length(name)
        } catch {
          report(error)
        }
      }
    default:
      throw ConfigDecodingError(
        "'gaps.outer' must be a number or a table of top, left, bottom and right",
        at: item.position)
    }
  }

  private mutating func menuBar(_ item: TOMLItem) throws(ConfigDecodingError) {
    for entry in try item.table("menu-bar").entries {
      let path = ["menu-bar", entry.key]
      do throws(ConfigDecodingError) {
        switch entry.key {
        case "style":
          config.menuBar.style = try entry.item.choice(
            path.dotted, MenuBarStyle.allCases.map { ($0.rawValue, $0) })
          record(path, entry.item)
        case "workspaces":
          try menuBarWorkspaces(entry.item, at: path)
        default:
          throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: entry.position)
        }
      } catch {
        report(error)
      }
    }
  }

  private mutating func menuBarWorkspaces(_ item: TOMLItem, at path: [String])
    throws(ConfigDecodingError)
  {
    let options = MenuBarWorkspaces.allCases.map { ($0.rawValue, $0) }
    switch item.value {
    case .string:
      let workspaces = try item.choice(path.dotted, options)
      config.menuBar.singleMonitorWorkspaces = workspaces
      config.menuBar.multiMonitorWorkspaces = workspaces
      record(path + ["single-monitor"], item)
      record(path + ["multi-monitor"], item)
    case .table(let table):
      for entry in table.entries {
        let entryPath = path + [entry.key]
        do throws(ConfigDecodingError) {
          let setting: WritableKeyPath<MenuBarSettings, MenuBarWorkspaces>
          switch entry.key {
          case "single-monitor": setting = \.singleMonitorWorkspaces
          case "multi-monitor": setting = \.multiMonitorWorkspaces
          default:
            throw ConfigDecodingError("Unknown key '\(entryPath.dotted)'", at: entry.position)
          }
          config.menuBar[keyPath: setting] = try entry.item.choice(entryPath.dotted, options)
          record(entryPath, entry.item)
        } catch {
          report(error)
        }
      }
    default:
      throw ConfigDecodingError(
        "'\(path.dotted)' must be a string or a table of single-monitor and multi-monitor",
        at: item.position)
    }
  }

  private mutating func layout(_ item: TOMLItem) throws(ConfigDecodingError) {
    for entry in try item.table("layout").entries {
      let path = ["layout", entry.key]
      do throws(ConfigDecodingError) {
        switch entry.key {
        case "default":
          config.layout.defaultKind = try entry.item.layoutKind(path.dotted)
          record(path, entry.item)
        case "dwindle", "bsp":
          try fields(of: entry.item, at: path) {
            (decoder, field, path) throws(ConfigDecodingError) in
            switch field.key {
            case "new-window":
              let before = try field.item.choice(
                path.dotted, [("after", false), ("before", true)])
              if entry.key == "bsp" {
                decoder.config.layout.bsp.placesNewWindowFirst = before
              } else {
                decoder.config.layout.dwindle.placesNewWindowFirst = before
              }
            default: throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: field.position)
            }
          }
        case "master-stack":
          try fields(of: entry.item, at: path) {
            (decoder, field, path) throws(ConfigDecodingError) in
            switch field.key {
            case "master-position":
              decoder.config.layout.masterStack.position = try field.item.choice(
                path.dotted,
                [
                  ("auto", nil), ("left", .left), ("right", .right), ("top", .top),
                  ("bottom", .bottom),
                ])
            case "master-size":
              decoder.config.layout.masterStack.size = try field.item.share(path.dotted)
            case "master-count":
              decoder.config.layout.masterStack.count = try field.item.count(path.dotted)
            case "new-window":
              decoder.config.layout.masterStack.placesNewWindowInMaster = try field.item.choice(
                path.dotted, [("stack", false), ("master", true)])
            default: throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: field.position)
            }
          }
        case "tree":
          try fields(of: entry.item, at: path) {
            (decoder, field, path) throws(ConfigDecodingError) in
            switch field.key {
            case "orientation":
              decoder.config.layout.tree.orientation = try field.item.choice(
                path.dotted, [("auto", nil), ("horizontal", .horizontal), ("vertical", .vertical)])
            case "normalize":
              decoder.config.layout.tree.normalizes = try field.item.bool(path.dotted)
            default: throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: field.position)
            }
          }
        case "scroll":
          try fields(of: entry.item, at: path) {
            (decoder, field, path) throws(ConfigDecodingError) in
            switch field.key {
            case "column-width":
              decoder.config.layout.scroll.columnWidth = try field.item.share(
                path.dotted, within: columnWidths)
            case "preset-column-widths":
              decoder.config.layout.scroll.presetColumnWidths = try field.item.shares(
                path.dotted, within: columnWidths)
            default: throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: field.position)
            }
          }
        default:
          throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: entry.position)
        }
      } catch {
        report(error)
      }
    }
  }

  private mutating func fields(
    of item: TOMLItem, at path: [String],
    _ decode: (inout ConfigDecoder, TOMLTable.Entry, [String]) throws(ConfigDecodingError) -> Void
  ) throws(ConfigDecodingError) {
    for field in try item.table(path.dotted).entries {
      do throws(ConfigDecodingError) {
        try decode(&self, field, path + [field.key])
        record(path + [field.key], field.item)
      } catch {
        report(error)
      }
    }
  }

  private mutating func workspaces(_ item: TOMLItem) throws(ConfigDecodingError) {
    for entry in try item.table("workspace").entries {
      do throws(ConfigDecodingError) {
        guard !entry.key.isEmpty else {
          throw ConfigDecodingError("Workspace names must not be empty", at: entry.position)
        }
        let name = WorkspaceName(rawValue: entry.key)
        var settings = config.settings(of: name) ?? WorkspaceSettings(name: name)
        try fields(of: entry.item, at: ["workspace", entry.key]) {
          (_, field, path) throws(ConfigDecodingError) in
          switch field.key {
          case "monitor": settings.monitor = try field.item.monitor(path.dotted)
          case "persistent": settings.isPersistent = try field.item.bool(path.dotted)
          case "layout": settings.layout = try field.item.layoutKind(path.dotted)
          default: throw ConfigDecodingError("Unknown key '\(path.dotted)'", at: field.position)
          }
        }
        if let index = config.workspaces.firstIndex(where: { $0.name == name }) {
          config.workspaces[index] = settings
        } else {
          config.workspaces.append(settings)
        }
      } catch {
        report(error)
      }
    }
  }

  private func commands(_ item: TOMLItem, _ name: String, allowsEmpty: Bool)
    throws(ConfigDecodingError) -> [Command]
  {
    var commands: [Command] = []
    for (text, position) in try item.strings(name) {
      let parsed: [Command]
      do {
        parsed = try Command.parse(text)
      } catch {
        throw ConfigDecodingError("\(error) in '\(name)'", at: position)
      }
      for case .mode(let mode) in parsed where !knownModes.contains(mode) {
        throw ConfigDecodingError("Unknown mode '\(mode)' in '\(name)'", at: position)
      }
      commands += parsed
    }
    guard allowsEmpty || !commands.isEmpty else {
      throw ConfigDecodingError("'\(name)' has no commands", at: item.position)
    }
    return commands
  }

  private mutating func modes(_ item: TOMLItem) throws(ConfigDecodingError) {
    for entry in try item.table("mode").entries {
      do throws(ConfigDecodingError) {
        guard !entry.key.isEmpty else {
          throw ConfigDecodingError("Mode names must not be empty", at: entry.position)
        }
        let mode = ModeName(rawValue: entry.key)
        let table = try entry.item.table("mode.\(mode)")
        var bindings = config.bindings(in: mode)
        for field in table.entries where field.key == "clear-bindings" {
          do throws(ConfigDecodingError) {
            if try field.item.bool("mode.\(mode).clear-bindings") {
              bindings = []
              changes.remove(under: ["mode", mode.rawValue, "binding"])
              record(["mode", mode.rawValue, "clear-bindings"], field.item)
            }
          } catch {
            report(error)
          }
        }
        for field in table.entries where field.key != "clear-bindings" {
          do throws(ConfigDecodingError) {
            guard field.key == "binding" else {
              throw ConfigDecodingError(
                "Unknown key 'mode.\(mode).\(field.key)'", at: field.position)
            }
            try merge(field.item, in: mode, into: &bindings)
          } catch {
            report(error)
          }
        }
        if let index = config.modes.firstIndex(where: { $0.name == mode }) {
          config.modes[index].bindings = bindings
        } else {
          config.modes.append(BindingMode(name: mode, bindings: bindings))
        }
      } catch {
        report(error)
      }
    }
  }

  private mutating func merge(
    _ item: TOMLItem, in mode: ModeName, into bindings: inout [Keybinding]
  ) throws(ConfigDecodingError) {
    let name = "mode.\(mode).binding"
    var seen: Set<Hotkey> = []
    for entry in try item.table(name).entries {
      do throws(ConfigDecodingError) {
        let hotkey: Hotkey
        do {
          hotkey = try Hotkey(parsing: entry.key)
        } catch {
          throw ConfigDecodingError(error.description, at: entry.position)
        }
        guard seen.insert(hotkey).inserted else {
          throw ConfigDecodingError(
            "Hotkey '\(hotkey)' is bound more than once in '\(name)'", at: entry.position)
        }
        if entry.item.value == .string("unbind") {
          bindings.removeAll { $0.hotkey == hotkey }
        } else {
          let binding = Keybinding(
            hotkey, try commands(entry.item, "\(name).\(entry.key)", allowsEmpty: false))
          if let index = bindings.firstIndex(where: { $0.hotkey == hotkey }) {
            bindings[index] = binding
          } else {
            bindings.append(binding)
          }
        }
        record(["mode", mode.rawValue, "binding", hotkey.description], entry.item)
      } catch {
        report(error)
      }
    }
  }

  private mutating func rules(_ item: TOMLItem) throws(ConfigDecodingError) {
    guard case .array(let elements) = item.value else {
      throw ConfigDecodingError("'rule' must be written as [[rule]] tables", at: item.position)
    }
    for element in elements {
      do throws(ConfigDecodingError) {
        let table = try element.table("rule")
        config.windowRules.append(try rule(table, at: element.position))
        if let origin {
          changes.add(table.entries.map { ($0.key, $0.item.value.rendered) }, from: origin)
        }
      } catch {
        report(error)
      }
    }
  }

  private func rule(_ table: TOMLTable, at position: TOMLPosition) throws(ConfigDecodingError)
    -> WindowRule
  {
    var rule = WindowRule(actions: [])
    for entry in table.entries {
      let field = "rule.\(entry.key)"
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
          throw ConfigDecodingError(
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
        throw ConfigDecodingError("Unknown key '\(field)'", at: entry.position)
      }
    }
    guard !rule.actions.isEmpty else {
      throw ConfigDecodingError("A rule needs an 'action'", at: position)
    }
    return rule
  }

  private func action(_ text: String, _ name: String, at position: TOMLPosition)
    throws(ConfigDecodingError) -> WindowRule.Action
  {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    switch (words.first, words.count) {
    case ("float"?, 1): return .float
    case ("tile"?, 1): return .tile
    case ("ignore"?, 1): return .ignore
    case ("workspace"?, 2): return .moveToWorkspace(WorkspaceName(rawValue: words[1]))
    default:
      throw ConfigDecodingError(
        "Unknown action '\(text)' in '\(name)': expected float, tile, ignore or workspace <name>",
        at: position)
    }
  }
}

extension [String] {
  fileprivate var dotted: String { joined(separator: ".") }
}

private let columnWidths = 5...100

extension TOMLItem {
  fileprivate func length(_ name: String) throws(ConfigDecodingError) -> Double {
    let number: Double
    switch value {
    case .integer(let integer): number = Double(integer)
    case .float(let float) where float.isFinite: number = float
    default: throw ConfigDecodingError("'\(name)' must be a number", at: position)
    }
    guard number >= 0 else {
      throw ConfigDecodingError("'\(name)' must not be negative", at: position)
    }
    return number
  }

  fileprivate func share(_ name: String, within range: ClosedRange<Int> = 5...95)
    throws(ConfigDecodingError) -> Double
  {
    if case .string(let text) = value, text.hasSuffix("%"),
      let percent = Double(text.dropLast()),
      (Double(range.lowerBound)...Double(range.upperBound)).contains(percent)
    {
      return percent / 100
    }
    throw ConfigDecodingError(
      "'\(name)' must be a percentage from \(range.lowerBound)% to \(range.upperBound)%, such as \"55%\"",
      at: position)
  }

  fileprivate func shares(_ name: String, within range: ClosedRange<Int>)
    throws(ConfigDecodingError)
    -> [Double]
  {
    guard case .array(let items) = value, !items.isEmpty else {
      throw ConfigDecodingError(
        "'\(name)' must be a non-empty array of percentages, such as [\"50%\", \"100%\"]",
        at: position)
    }
    var shares: [Double] = []
    for item in items {
      shares.append(try item.share(name, within: range))
    }
    return shares
  }

  fileprivate func count(_ name: String) throws(ConfigDecodingError) -> Int {
    guard case .integer(let count) = value, count >= 1 else {
      throw ConfigDecodingError("'\(name)' must be a whole number from 1", at: position)
    }
    return count
  }

  fileprivate func layoutKind(_ name: String) throws(ConfigDecodingError) -> LayoutKind {
    try choice(name, LayoutKind.allCases.map { ($0.rawValue, $0) })
  }

  fileprivate func monitor(_ name: String) throws(ConfigDecodingError) -> MonitorPattern {
    switch value {
    case .integer(let index) where index >= 1:
      return .index(index)
    case .string(let text) where !text.isEmpty:
      return MonitorPattern(text)
    default:
      throw ConfigDecodingError(
        "'\(name)' must be \"main\", \"secondary\", a monitor name or a number from 1",
        at: position)
    }
  }

  fileprivate func bool(_ name: String) throws(ConfigDecodingError) -> Bool {
    guard case .boolean(let flag) = value else {
      throw ConfigDecodingError("'\(name)' must be true or false", at: position)
    }
    return flag
  }

  func string(_ name: String) throws(ConfigDecodingError) -> String {
    guard case .string(let text) = value else {
      throw ConfigDecodingError("'\(name)' must be a string", at: position)
    }
    return text
  }

  fileprivate func table(_ name: String) throws(ConfigDecodingError) -> TOMLTable {
    guard case .table(let table) = value else {
      throw ConfigDecodingError("'\(name)' must be a table", at: position)
    }
    return table
  }

  fileprivate func strings(_ name: String) throws(ConfigDecodingError) -> [(String, TOMLPosition)] {
    let message = "'\(name)' must be a string or an array of strings"
    switch value {
    case .string(let text):
      return [(text, position)]
    case .array(let items):
      var strings: [(String, TOMLPosition)] = []
      for item in items {
        guard case .string(let text) = item.value else {
          throw ConfigDecodingError(message, at: item.position)
        }
        strings.append((text, item.position))
      }
      return strings
    default:
      throw ConfigDecodingError(message, at: position)
    }
  }

  fileprivate func choice<Option>(_ name: String, _ options: [(String, Option)])
    throws(ConfigDecodingError) -> Option
  {
    if case .string(let text) = value, let option = options.first(where: { $0.0 == text }) {
      return option.1
    }
    let names = options.map { "\"\($0.0)\"" }.joined(separator: ", ")
    throw ConfigDecodingError("'\(name)' must be one of \(names)", at: position)
  }
}
