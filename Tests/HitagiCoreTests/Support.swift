@testable import HitagiCore

let mainMonitor = Monitor(
  id: MonitorID(rawValue: "main"),
  name: "Built-in",
  frame: Rect(x: 0, y: 0, width: 1000, height: 600),
  visibleFrame: Rect(x: 0, y: 0, width: 1000, height: 600),
  isMain: true
)

let leftMonitor = Monitor(
  id: MonitorID(rawValue: "left"),
  name: "Left",
  frame: Rect(x: -1000, y: 0, width: 1000, height: 600),
  visibleFrame: Rect(x: -1000, y: 0, width: 1000, height: 600),
  isMain: false
)

let rightMonitor = Monitor(
  id: MonitorID(rawValue: "right"),
  name: "External",
  frame: Rect(x: 1000, y: 0, width: 800, height: 600),
  visibleFrame: Rect(x: 1000, y: 0, width: 800, height: 600),
  isMain: false
)

let pid = ProcessID(rawValue: 100)

let otherPID = ProcessID(rawValue: 200)

let serviceMode = ModeName(rawValue: "service")

let gaplessConfig = Config.blank.with {
  $0.layout = LayoutSettings(
    defaultKind: .tree,
    dwindle: LayoutSettings.Dwindle(placesNewWindowFirst: false),
    bsp: LayoutSettings.BSP(placesNewWindowFirst: false),
    masterStack: LayoutSettings.MasterStack(
      position: nil, size: 0.55, count: 1, placesNewWindowInMaster: false),
    tree: LayoutSettings.Tree(orientation: nil, normalizes: true),
    scroll: LayoutSettings.Scroll(
      columnWidth: 0.5, presetColumnWidths: [33.333 / 100, 0.5, 66.667 / 100])
  )
  $0.modes = [
    BindingMode(
      name: ModeName.main,
      bindings: [
        Keybinding(Hotkey([.option, .shift], .semicolon), [.mode(serviceMode)]),
        Keybinding(Hotkey(.option, .space), [.focusKind([.floating, .tiling])]),
      ]),
    BindingMode(
      name: serviceMode,
      bindings: [
        Keybinding(
          Hotkey([], .f), [.fullscreen(.toggle, keepsOuterGaps: true), .mode(ModeName.main)])
      ]),
  ]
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
      state.open(raw)
    }
    return state
  }

  static func withOtherAppOnWorkspace2() throws -> CoreState {
    var state = make(windows: [1])
    state.send(.appLaunched(App(pid: otherPID, bundleID: "com.example.other", name: "Other")))
    try state.run("workspace 2")
    state.send(
      .windowCreated(
        WindowInfo(
          id: window(2), pid: otherPID, title: "Other 2",
          frame: Rect(x: 10, y: 10, width: 300, height: 200))))
    state.send(.focusObserved(otherPID, window(2), afterRevision: state.revision))
    try state.run("workspace 1")
    return state
  }

  @discardableResult
  mutating func send(_ event: Event) -> [Effect] {
    reduce(&self, event)
  }

  @discardableResult
  mutating func open(_ raw: UInt32) -> [Effect] {
    send(.windowCreated(info(raw)))
      + send(.focusObserved(pid, window(raw), afterRevision: revision))
  }

  @discardableResult
  mutating func drag(_ raw: UInt32, to frame: Rect, droppingAt location: Point? = nil)
    -> [Effect]
  {
    send(.mouseButtonChanged(isPressed: true, location: frame.center))
    send(.windowFrameObserved(window(raw), frame, afterRevision: revision))
    return send(.mouseButtonChanged(isPressed: false, location: location ?? frame.center))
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
    return workspaces[name].map { describe($0.layout, context: layoutContext(for: name)) } ?? "-"
  }
}

func describe(_ layout: WorkspaceLayout, context: LayoutContext) -> String {
  switch layout {
  case .dwindle(let dwindle): describe(.container(dwindle.root))
  case .bsp(let bsp): describe(.container(bsp.root))
  case .tree(let tree): describe(.container(tree.root))
  case .masterStack(let masterStack): describe(.container(masterStack.tree(context)))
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

func placementRevision(of raw: UInt32, in effects: [Effect]) -> Revision? {
  for case .app(_, .place(window(raw), _, let revision)) in effects {
    return revision
  }
  return nil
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
