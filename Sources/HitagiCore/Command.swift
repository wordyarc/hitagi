import Foundation

public enum Command: Hashable, Sendable, Codable {
  case focus(Direction)
  case focusInOrder(Order)
  case focusWindow(WindowID)
  case focusKind([WindowKind])
  case focusParent
  case focusChild
  case moveInOrder(Order)
  case swap(Direction)
  case promote
  case edit(LayoutEdit)
  case layout([LayoutKind])
  case float(Toggle)
  case fullscreen(Toggle, keepsOuterGaps: Bool)
  case workspace(WorkspaceTarget)
  case moveToWorkspace(WorkspaceTarget, focusFollowsWindow: Bool)
  case focusMonitor(MonitorTarget)
  case moveWorkspaceToMonitor(MonitorTarget)
  case moveToMonitor(MonitorTarget, focusFollowsWindow: Bool)
  case close
  case mode(String)
  case exec(String)
  case reloadConfig
  case enable(Toggle)
}

extension Command {
  var isEnable: Bool {
    if case .enable = self { true } else { false }
  }
}

public enum LayoutEdit: Hashable, Sendable, Codable {
  case move(Direction)
  case resize(ResizeDimension, Adjustment<Double>)
  case balanceSizes
  case orientation([Orientation])
  case joinWith(Direction)
  case split(Split)
  case containerLayout([ContainerLayout])
  case flatten
  case masterSize(Adjustment<Double>)
  case masterCount(Adjustment<Int>)
  case consumeOrExpel(Direction)
  case columnWidth(ColumnWidth)
  case maximizeColumn(Toggle)
  case centerColumn
}

public enum Order: Hashable, Sendable, Codable {
  case next
  case previous
}

public enum Split: Hashable, Sendable, Codable {
  case horizontal
  case vertical
  case toggle
}

public enum ResizeDimension: Hashable, Sendable, Codable {
  case width
  case height
  case smart
  case smartOpposite
}

public enum ColumnWidth: Hashable, Sendable, Codable {
  case preset(Order)
  case share(Adjustment<Double>)
}

public enum Adjustment<Value: Hashable & Sendable & Codable>: Hashable, Sendable, Codable {
  case by(Value)
  case to(Value)
}

public enum Toggle: Hashable, Sendable, Codable {
  case on
  case off
  case toggle

  func resolve(_ isOn: Bool) -> Bool {
    switch self {
    case .on: true
    case .off: false
    case .toggle: !isOn
    }
  }
}

public enum WorkspaceTarget: Hashable, Sendable, Codable {
  case name(WorkspaceName, autoBackAndForth: Bool = false)
  case relative(Order, wrapsAround: Bool = false)
  case backAndForth
}

public enum MonitorTarget: Hashable, Sendable, Codable {
  case direction(Direction)
  case relative(Order, wrapsAround: Bool = false)
  case pattern(MonitorPattern)
}

public enum MonitorPattern: Hashable, Sendable, Codable {
  case main
  case secondary
  case index(Int)
  case name(String)

  public init(_ text: String) {
    switch text {
    case "main": self = .main
    case "secondary": self = .secondary
    default:
      if let index = Int(text), index > 0 {
        self = .index(index)
      } else {
        self = .name(text)
      }
    }
  }

  func resolve(in monitors: [Monitor]) -> Monitor? {
    switch self {
    case .main:
      monitors.first(where: \.isMain) ?? monitors.first
    case .secondary:
      monitors.count > 1 ? monitors.first { !$0.isMain } : nil
    case .index(let index):
      monitors.indices.contains(index - 1) ? monitors[index - 1] : nil
    case .name(let name):
      monitors.first { $0.id.rawValue == name }
        ?? monitors.first { $0.name.range(of: name, options: .caseInsensitive) != nil }
    }
  }
}

public struct CommandRequest: Hashable, Sendable, Codable {
  public var id: RequestID?
  public var commands: [Command]
  public var window: WindowID?

  public init(id: RequestID? = nil, commands: [Command], window: WindowID? = nil) {
    self.id = id
    self.commands = commands
    self.window = window
  }
}

public enum CommandResult: Hashable, Sendable {
  case success
  case failure(String)
}

extension Adjustment where Value: AdditiveArithmetic {
  func applied(to value: Value) -> Value {
    switch self {
    case .by(let delta): value + delta
    case .to(let target): target
    }
  }
}
