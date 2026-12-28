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
  public var name: ModeName
  public var bindings: [Keybinding]

  public init(name: ModeName, bindings: [Keybinding]) {
    self.name = name
    self.bindings = bindings
  }
}

public struct WindowRule: Hashable, Sendable, Codable {
  public enum Action: Hashable, Sendable, Codable {
    case float
    case tile
    case ignore
    case moveToWorkspace(WorkspaceName)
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

public enum LayoutKind: String, Hashable, Sendable, Codable, CaseIterable {
  case dwindle
  case bsp
  case masterStack = "master-stack"
  case tree
  case scroll
}

public enum MenuBarStyle: String, Hashable, Sendable, Codable, CaseIterable {
  case names
  case icon
}

public enum MenuBarWorkspaces: String, Hashable, Sendable, Codable, CaseIterable {
  case focused
  case visible
  case allByMonitor = "all-by-monitor"
  case allByName = "all-by-name"
}

public struct MenuBarSettings: Hashable, Sendable, Codable {
  public var style: MenuBarStyle
  public var singleMonitorWorkspaces: MenuBarWorkspaces
  public var multiMonitorWorkspaces: MenuBarWorkspaces

  func workspaces(monitorCount: Int) -> MenuBarWorkspaces {
    monitorCount > 1 ? multiMonitorWorkspaces : singleMonitorWorkspaces
  }
}

public enum MasterPosition: String, Hashable, Sendable, Codable {
  case left
  case right
  case top
  case bottom

  var orientation: Orientation {
    switch self {
    case .left, .right: .horizontal
    case .top, .bottom: .vertical
    }
  }

  var isLast: Bool { self == .right || self == .bottom }

  func turned(to orientation: Orientation) -> MasterPosition {
    switch (orientation, isLast) {
    case (.horizontal, false): .left
    case (.horizontal, true): .right
    case (.vertical, false): .top
    case (.vertical, true): .bottom
    }
  }
}

public struct LayoutSettings: Hashable, Sendable, Codable {
  public struct Dwindle: Hashable, Sendable, Codable {
    public var placesNewWindowFirst: Bool
  }

  public struct BSP: Hashable, Sendable, Codable {
    public var placesNewWindowFirst: Bool
  }

  public struct MasterStack: Hashable, Sendable, Codable {
    public var position: MasterPosition?
    public var size: Double
    public var count: Int
    public var placesNewWindowInMaster: Bool
  }

  public struct Tree: Hashable, Sendable, Codable {
    public var orientation: Orientation?
    public var normalizes: Bool
  }

  public struct Scroll: Hashable, Sendable, Codable {
    public var columnWidth: Double
    public var presetColumnWidths: [Double]
  }

  public var defaultKind: LayoutKind
  public var dwindle: Dwindle
  public var bsp: BSP
  public var masterStack: MasterStack
  public var tree: Tree
  public var scroll: Scroll
}

public struct WorkspaceSettings: Hashable, Sendable, Codable {
  public var name: WorkspaceName
  public var monitor: MonitorPattern?
  public var isPersistent: Bool
  public var layout: LayoutKind?

  public init(
    name: WorkspaceName, monitor: MonitorPattern? = nil, isPersistent: Bool = false,
    layout: LayoutKind? = nil
  ) {
    self.name = name
    self.monitor = monitor
    self.isPersistent = isPersistent
    self.layout = layout
  }
}

public struct Config: Hashable, Sendable, Codable {
  public var innerGap: Double
  public var outerGaps: Insets
  public var layout: LayoutSettings
  public var workspaces: [WorkspaceSettings]
  public var modes: [BindingMode]
  public var windowRules: [WindowRule]
  public var startupCommands: [Command]
  public var menuBar: MenuBarSettings

  public func bindings(in mode: ModeName) -> [Keybinding] {
    modes.first { $0.name == mode }?.bindings ?? []
  }

  public func settings(of workspace: WorkspaceName) -> WorkspaceSettings? {
    workspaces.first { $0.name == workspace }
  }

  var persistentWorkspaces: [WorkspaceName] {
    workspaces.filter(\.isPersistent).map(\.name)
  }
}

extension Config {
  public static let blank = Config(
    innerGap: 0,
    outerGaps: .zero,
    layout: LayoutSettings(
      defaultKind: .tree,
      dwindle: LayoutSettings.Dwindle(placesNewWindowFirst: false),
      bsp: LayoutSettings.BSP(placesNewWindowFirst: false),
      masterStack: LayoutSettings.MasterStack(
        position: nil, size: 0.5, count: 1, placesNewWindowInMaster: false),
      tree: LayoutSettings.Tree(orientation: nil, normalizes: false),
      scroll: LayoutSettings.Scroll(columnWidth: 0.5, presetColumnWidths: [0.5])
    ),
    workspaces: [],
    modes: [],
    windowRules: [],
    startupCommands: [],
    menuBar: MenuBarSettings(
      style: .names, singleMonitorWorkspaces: .focused, multiMonitorWorkspaces: .allByMonitor)
  )
}
