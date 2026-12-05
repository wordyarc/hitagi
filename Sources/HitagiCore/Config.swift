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
  public var titlePattern: String?
  public var subrole: String?
  public var actions: [Action]

  public init(
    bundleID: String? = nil,
    appName: String? = nil,
    titlePattern: String? = nil,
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
    if let titlePattern {
      guard let regex = try? Regex(titlePattern), info.title.contains(regex) else { return false }
    }
    return true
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
  public var flattensSingleChildContainers: Bool
  public var alternatesNestedOrientation: Bool
  public var persistentWorkspaces: [String]
  public var workspaceAssignments: [WorkspaceAssignment]
  public var modes: [BindingMode]
  public var windowRules: [WindowRule]
  public var startupCommands: [Command]

  public init(
    innerGap: Double = 8,
    outerGaps: Insets = Insets(all: 8),
    defaultOrientation: Orientation? = nil,
    defaultLayout: ContainerLayout = .tiles,
    accordionPadding: Double = 30,
    flattensSingleChildContainers: Bool = true,
    alternatesNestedOrientation: Bool = true,
    persistentWorkspaces: [String] = [],
    workspaceAssignments: [WorkspaceAssignment] = [],
    modes: [BindingMode] = Config.defaultModes,
    windowRules: [WindowRule] = [],
    startupCommands: [Command] = []
  ) {
    self.innerGap = innerGap
    self.outerGaps = outerGaps
    self.defaultOrientation = defaultOrientation
    self.defaultLayout = defaultLayout
    self.accordionPadding = accordionPadding
    self.flattensSingleChildContainers = flattensSingleChildContainers
    self.alternatesNestedOrientation = alternatesNestedOrientation
    self.persistentWorkspaces = persistentWorkspaces
    self.workspaceAssignments = workspaceAssignments
    self.modes = modes
    self.windowRules = windowRules
    self.startupCommands = startupCommands
  }

  public static let `default` = Config()

  public func bindings(in mode: String) -> [Keybinding] {
    modes.first { $0.name == mode }?.bindings ?? []
  }

  public static let defaultModes: [BindingMode] = {
    let directions: [(Key, Direction)] = [(.h, .left), (.j, .down), (.k, .up), (.l, .right)]
    let digits: [Key] = [
      .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9, .digit0,
    ]
    let letters: [Key] = [
      .a, .b, .c, .d, .e, .f, .g, .i, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z,
    ]
    let workspaces =
      digits.enumerated().map { ($1, String($0 + 1)) }
      + letters.map { ($0, $0.rawValue.uppercased()) }
    var main: [Keybinding] = []
    main += directions.map { Keybinding(Hotkey(.option, $0), [.focus($1)]) }
    main += directions.map { Keybinding(Hotkey([.option, .shift], $0), [.move($1)]) }
    main += workspaces.map {
      Keybinding(
        Hotkey(.option, $0), [.workspace(.name($1), wrapsAround: false, autoBackAndForth: false)])
    }
    main += workspaces.map {
      Keybinding(
        Hotkey([.option, .shift], $0),
        [.moveNodeToWorkspace(.name($1), wrapsAround: false, focusFollowsWindow: false)])
    }
    main += [
      Keybinding(Hotkey(.option, .slash), [.layout([.tiles, .horizontal, .vertical])]),
      Keybinding(Hotkey(.option, .comma), [.layout([.accordion, .horizontal, .vertical])]),
      Keybinding(Hotkey(.option, .minus), [.resize(.smart, .by(-50))]),
      Keybinding(Hotkey(.option, .equal), [.resize(.smart, .by(50))]),
      Keybinding(Hotkey([.option, .shift], .space), [.layout([.floating, .tiling])]),
      Keybinding(
        Hotkey(.option, .tab),
        [.workspace(.backAndForth, wrapsAround: false, autoBackAndForth: false)]),
      Keybinding(
        Hotkey([.option, .shift], .tab), [.moveWorkspaceToMonitor(.next, wrapsAround: true)]),
      Keybinding(Hotkey([.option, .shift], .semicolon), [.mode("service")]),
    ]
    let service = [
      Keybinding(Hotkey([], .escape), [.reloadConfig, .mode(mainMode)]),
      Keybinding(Hotkey([], .r), [.flattenWorkspaceTree, .mode(mainMode)]),
      Keybinding(Hotkey([], .f), [.fullscreen(.toggle, keepsOuterGaps: true), .mode(mainMode)]),
      Keybinding(Hotkey([], .b), [.balanceSizes, .mode(mainMode)]),
      Keybinding(Hotkey([], .backspace), [.close, .mode(mainMode)]),
    ]
    return [
      BindingMode(name: mainMode, bindings: main), BindingMode(name: "service", bindings: service),
    ]
  }()
}
