import Foundation

public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  public static let command = Modifiers(rawValue: 1 << 0)
  public static let option = Modifiers(rawValue: 1 << 1)
  public static let control = Modifiers(rawValue: 1 << 2)
  public static let shift = Modifiers(rawValue: 1 << 3)
}

public struct Hotkey: Hashable, Sendable, Codable {
  public var modifiers: Modifiers
  public var key: Key

  public init(_ modifiers: Modifiers, _ key: Key) {
    self.modifiers = modifiers
    self.key = key
  }
}

public struct Keybinding: Hashable, Sendable, Codable {
  public var hotkey: Hotkey
  public var commands: [Command]

  public init(_ hotkey: Hotkey, _ commands: [Command]) {
    self.hotkey = hotkey
    self.commands = commands
  }
}

public struct BindingMode: Hashable, Sendable, Codable {
  public var name: String
  public var bindings: [Keybinding]

  public init(name: String, bindings: [Keybinding]) {
    self.name = name
    self.bindings = bindings
  }
}

public struct WindowRule: Hashable, Sendable, Codable {
  public enum Action: Hashable, Sendable, Codable {
    case float
    case tile
    case ignore
    case moveToWorkspace(String)
  }

  public var bundleID: String?
  public var appName: String?
  public var titlePattern: TitlePattern?
  public var subrole: String?
  public var actions: [Action]

  public init(
    bundleID: String? = nil,
    appName: String? = nil,
    titlePattern: TitlePattern? = nil,
    subrole: String? = nil,
    actions: [Action]
  ) {
    self.bundleID = bundleID
    self.appName = appName
    self.titlePattern = titlePattern
    self.subrole = subrole
    self.actions = actions
  }

  func matches(_ info: WindowInfo, app: App?) -> Bool {
    if let bundleID, app?.bundleID != bundleID { return false }
    if let appName, app?.name != appName { return false }
    if let subrole, info.subrole != subrole { return false }
    if let titlePattern, !titlePattern.matches(info.title) { return false }
    return true
  }
}

public struct TitlePattern: Hashable, Sendable, Codable {
  public let source: String
  private let expression: NSRegularExpression

  public init(_ source: String) throws {
    self.source = source
    expression = try NSRegularExpression(pattern: source)
  }

  public init(from decoder: any Decoder) throws {
    try self.init(decoder.singleValueContainer().decode(String.self))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(source)
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.source == rhs.source
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(source)
  }

  func matches(_ text: String) -> Bool {
    expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
}

public struct WorkspaceAssignment: Hashable, Sendable, Codable {
  public var workspace: String
  public var monitor: MonitorPattern

  public init(workspace: String, monitor: MonitorPattern) {
    self.workspace = workspace
    self.monitor = monitor
  }
}

public struct Config: Hashable, Sendable, Codable {
  public static let mainMode = "main"

  public var innerGap: Double
  public var outerGaps: Insets
  public var defaultOrientation: Orientation?
  public var defaultLayout: ContainerLayout
  public var accordionPadding: Double
  public var accordionTabHeight: Double
  public var minTileWidth: Double
  public var minTileHeight: Double
  public var flattensSingleChildContainers: Bool
  public var alternatesNestedOrientation: Bool
  public var flashesFocus: Bool
  public var persistentWorkspaces: [String]
  public var workspaceAssignments: [WorkspaceAssignment]
  public var modes: [BindingMode]
  public var windowRules: [WindowRule]
  public var startupCommands: [Command]

  public func bindings(in mode: String) -> [Keybinding] {
    modes.first { $0.name == mode }?.bindings ?? []
  }
}
