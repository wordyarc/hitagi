@testable import HitagiConfig
@testable import HitagiCore

let mainMonitor = Monitor(
  id: MonitorID(rawValue: "main"),
  name: "Built-in",
  frame: Rect(x: 0, y: 0, width: 1000, height: 600),
  visibleFrame: Rect(x: 0, y: 0, width: 1000, height: 600),
  isMain: true
)

let rightMonitor = Monitor(
  id: MonitorID(rawValue: "right"),
  name: "External",
  frame: Rect(x: 1000, y: 0, width: 800, height: 600),
  visibleFrame: Rect(x: 1000, y: 0, width: 800, height: 600),
  isMain: false
)

let pid = ProcessID(rawValue: 100)
let gaplessConfig = Config.default.with {
  $0.innerGap = 0
  $0.outerGaps = .zero
  $0.layout.defaultKind = .tree
}

extension Config {
  func with(_ change: (inout Config) -> Void) -> Config {
    var config = self
    change(&config)
    return config
  }
}

func window(_ raw: UInt32) -> WindowID {
  WindowID(rawValue: raw)
}

func info(
  _ raw: UInt32, frame: Rect = Rect(x: 10, y: 10, width: 300, height: 200),
  subrole: String = "AXStandardWindow"
)
  -> WindowInfo
{
  WindowInfo(id: window(raw), pid: pid, title: "Window \(raw)", subrole: subrole, frame: frame)
}

extension CoreState {
  static func make(
    config: Config = gaplessConfig,
    monitors: [Monitor] = [mainMonitor],
    windows: [UInt32] = []
  ) -> CoreState {
    var state = CoreState(config: config)
    state.send(.configLoaded(config))
    state.send(.monitorsChanged(monitors))
    state.send(.appLaunched(App(pid: pid, bundleID: "com.example.app", name: "Example")))
    for raw in windows {
      state.send(.windowCreated(info(raw)))
      state.send(.focusObserved(pid, window(raw), afterRevision: state.revision))
    }
    return state
  }

  @discardableResult
  mutating func send(_ event: Event) -> [Effect] {
    reduce(&self, event)
  }

  @discardableResult
  mutating func run(_ text: String) throws -> [Effect] {
    send(.command(CommandRequest(commands: try Command.parse(text))))
  }

  mutating func result(of text: String) throws -> CommandResult? {
    let id = RequestID(rawValue: 1)
    let effects = send(.command(CommandRequest(id: id, commands: try Command.parse(text))))
    for case .reply(id, let result) in effects {
      return result
    }
    return nil
  }

  func frame(of raw: UInt32) -> Rect? {
    guard let window = windows[window(raw)] else { return nil }
    return frames(of: window.workspace)[window.id]
  }

  func tree(_ workspace: WorkspaceName? = nil) -> String {
    let name = workspace ?? focusedWorkspace
    return workspaces[name].map { describe($0.tiling, context: layoutContext(for: name)) } ?? "-"
  }

  func treeRoot(_ workspace: WorkspaceName) -> Container? {
    switch workspaces[workspace]?.tiling {
    case .dwindle(let layout)?: layout.root
    case .tree(let layout)?: layout.root
    default: nil
    }
  }

  func masterLayout(_ workspace: WorkspaceName) -> MasterLayout? {
    guard case .master(let master)? = workspaces[workspace]?.tiling else { return nil }
    return master
  }
}

func describe(_ tiling: Tiling, context: LayoutContext) -> String {
  switch tiling {
  case .dwindle(let dwindle): describe(.container(dwindle.root))
  case .tree(let tree): describe(.container(tree.root))
  case .master(let master): describe(.container(master.tree(context)))
  case .scroll(let strip):
    "s["
      + strip.columns.map { $0.windows.map { String($0.rawValue) }.joined(separator: " ") }
      .joined(separator: " | ") + "]"
  }
}

func describe(_ node: Node) -> String {
  switch node {
  case .window(let id):
    return String(id.rawValue)
  case .container(let container):
    let prefix =
      (container.showsTabs ? "t" : "") + (container.axis == .horizontal ? "h" : "v")
    return prefix + "[" + container.children.map { describe($0.node) }.joined(separator: " ") + "]"
  }
}

func placements(in effects: [Effect]) -> [WindowID: Placement] {
  var result: [WindowID: Placement] = [:]
  for case .app(_, .place(let id, let placement, _)) in effects {
    result[id] = placement
  }
  return result
}

struct SeededGenerator: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
