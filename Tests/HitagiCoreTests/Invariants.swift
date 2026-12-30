import Testing

@testable import HitagiCore

struct SessionFuzzer {
  enum Mix {
    case everything
    case withoutDepartures
  }

  static let apps = [pid, otherPID, ProcessID(rawValue: 300)]

  static let topologies: [[Monitor]] = {
    let wide = Monitor(
      id: mainMonitor.id, name: "Built-in", frame: Rect(x: 0, y: 0, width: 1200, height: 700),
      visibleFrame: Rect(x: 0, y: 25, width: 1200, height: 675), isMain: true)
    let shifted = Monitor(
      id: rightMonitor.id, name: "External", frame: Rect(x: 1200, y: 0, width: 800, height: 600),
      visibleFrame: Rect(x: 1200, y: 0, width: 800, height: 600), isMain: false)
    return [
      [mainMonitor], [mainMonitor, rightMonitor], [rightMonitor], [], [wide], [wide, shifted],
      [leftMonitor, mainMonitor, rightMonitor],
    ]
  }()

  static let commands = [
    "focus left", "focus right", "focus up", "focus down",
    "move left", "move right", "move up", "move down",
    "swap left", "swap down", "join-with right", "join-with up",
    "orientation horizontal vertical", "float toggle", "layout dwindle bsp master-stack tree",
    "promote",
    "focus next", "focus prev", "move next", "move prev",
    "resize smart +50", "resize smart-opposite -70", "balance-sizes", "flatten-workspace-tree",
    "fullscreen", "master-size +10%", "master-size 20%", "master-count +1", "master-count -1",
    "workspace 1", "workspace 2", "workspace 3", "workspace next --wrap-around",
    "workspace-back-and-forth",
    "move-to-workspace 2", "move-to-workspace 3 --focus-follows-window",
    "focus-monitor next --wrap-around", "move-workspace-to-monitor next --wrap-around",
    "move-to-monitor next", "enable toggle", "layout scroll tree", "consume-or-expel left",
    "consume-or-expel right", "column-width next", "column-width -20%", "center-column",
    "maximize-column",
    "split vertical", "split toggle", "container-layout tabbed stacked tiles", "focus parent",
    "focus child",
  ]

  static func config(_ layout: LayoutKind, seed: UInt64) -> Config {
    gaplessConfig.with {
      $0.innerGap = seed % 4 < 2 ? 0 : 6
      $0.outerGaps = Insets(all: 10)
      $0.layout.defaultKind = layout
      $0.layout.bsp.placesNewWindowFirst = seed.isMultiple(of: 2)
      $0.layout.masterStack.count = Int(seed % 3) + 1
      $0.layout.tree.normalizes = seed.isMultiple(of: 2)
      $0.workspaces =
        seed.isMultiple(of: 3)
        ? [WorkspaceSettings(name: "3", monitor: .secondary, isPersistent: seed.isMultiple(of: 9))]
        : []
      $0.menuBar.singleMonitorWorkspaces =
        [.focused, .allByMonitor, .focused, .allByName][Int(seed % 4)]
      $0.menuBar.multiMonitorWorkspaces = seed % 5 == 4 ? .allByName : .allByMonitor
    }
  }

  private(set) var appliedFocus = Revision.initial
  private var generator: SeededGenerator
  private let mix: Mix
  private var nextWindow: UInt32 = 1
  private var staleRevision = Revision.initial

  init(seed: UInt64, mix: Mix = .everything) {
    generator = SeededGenerator(state: seed)
    self.mix = mix
  }

  mutating func note(_ effects: [Effect]) {
    for effect in effects {
      switch effect {
      case .app(_, .focus(_, let revision)), .releaseFocus(let revision):
        appliedFocus = max(appliedFocus, revision)
      default:
        break
      }
    }
  }

  mutating func events(for state: CoreState) throws -> [Event] {
    if Int.random(in: 0..<8, using: &generator) == 0 {
      staleRevision = state.revision
    }
    if let events = try event(Int.random(in: 0..<32, using: &generator), in: state) {
      return events
    }
    let text = Self.commands.randomElement(using: &generator)!
    return [.command(CommandRequest(commands: try Command.parse(text)))]
  }

  mutating func batch(after state: CoreState) throws -> [Event] {
    var scratch = state
    var batch: [Event] = []
    for _ in 0..<Int.random(in: 1...6, using: &generator) {
      for event in try events(for: scratch) {
        scratch.send(event)
        batch.append(event)
      }
    }
    return batch
  }

  private mutating func event(_ roll: Int, in state: CoreState) throws -> [Event]? {
    let known = state.windows.keys.sorted()
    let id = known.randomElement(using: &generator)
    let app = Self.apps.randomElement(using: &generator)!
    let isLaunched = state.apps[app] != nil
    switch roll {
    case 0..<5:
      guard isLaunched else { return [.appLaunched(Self.app(app))] }
      defer { nextWindow += 1 }
      let subrole = Int.random(in: 0..<6, using: &generator) == 0 ? "AXDialog" : "AXStandardWindow"
      return [
        .windowCreated(
          WindowInfo(
            id: window(nextWindow), pid: app, title: "Window \(nextWindow)", subrole: subrole,
            frame: Rect(x: 10, y: 40, width: 300, height: 200)))
      ]
    case 5:
      return id.map { [.windowDestroyed($0)] }
    case 6:
      guard let id, let owner = state.windows[id]?.pid else { return nil }
      return [.focusObserved(owner, id, afterRevision: stamp(in: state))]
    case 7:
      return id.map {
        [.windowMinimizedChanged($0, isMinimized: state.windows[$0]?.isMinimized == false)]
      }
    case 8:
      return id.map {
        [
          .windowNativeFullscreenChanged(
            $0, isFullscreen: state.windows[$0]?.isNativeFullscreen == false)
        ]
      }
    case 9:
      return [.monitorsChanged(Self.topologies.randomElement(using: &generator)!)]
    case 10:
      return [.sessionChanged(isActive: !state.readiness.isSessionActive)]
    case 11:
      return [.accessibilityChanged(isGranted: !state.readiness.isAccessibilityGranted)]
    case 12:
      let layout = LayoutKind.allCases.randomElement(using: &generator)!
      return [.configLoaded(Self.config(layout, seed: .random(in: 0..<12, using: &generator)))]
    case 13:
      guard isLaunched else { return nil }
      let kept = known.filter { state.windows[$0]?.pid == app && Bool.random(using: &generator) }
      return [.appSnapshot(app, kept.compactMap { state.windows[$0].map(Self.info) })]
    case 14:
      guard let id else { return nil }
      let frame = Rect(
        x: Double(Int.random(in: -200...1800, using: &generator)),
        y: Double(Int.random(in: 0...400, using: &generator)), width: 400, height: 300)
      return [.windowFrameObserved(id, frame, afterRevision: stamp(in: state))]
    case 15 where mix == .everything:
      return [isLaunched ? .appTerminated(app) : .appLaunched(Self.app(app))]
    case 16 where mix == .everything && isLaunched:
      return [.appHiddenChanged(app, isHidden: state.apps[app]?.isHidden == false)]
    case 17:
      return id.flatMap { drag($0, in: state) }
    case 18:
      guard let id, let replaced = state.windows[id] else { return nil }
      defer { nextWindow += 1 }
      return [
        .windowReplaced(
          id,
          by: WindowInfo(
            id: window(nextWindow), pid: replaced.pid, title: "Tab \(nextWindow)",
            frame: replaced.frame, isMinimized: replaced.isMinimized,
            isNativeFullscreen: replaced.isNativeFullscreen))
      ]
    case 19:
      return id.map { [.windowStrayed($0, afterRevision: stamp(in: state))] }
    case 20:
      guard let id, let owner = state.windows[id]?.pid else { return nil }
      let returned = Bool.random(using: &generator) ? id : known.randomElement(using: &generator)!
      let popup = window(1_000_000)
      return [
        .focusObserved(owner, popup, main: id, afterRevision: stamp(in: state)),
        .focusObserved(
          state.windows[returned]!.pid, returned, main: returned, afterRevision: stamp(in: state)),
      ]
    case 21:
      let command = Self.commands.randomElement(using: &generator)!
      return [
        .monitorsChanging,
        .command(CommandRequest(commands: try Command.parse(command))),
        .monitorsChanged(Self.topologies.randomElement(using: &generator)!),
      ]
    default:
      return nil
    }
  }

  private mutating func stamp(in state: CoreState) -> Revision {
    switch mix {
    case .everything:
      [appliedFocus, staleRevision, state.revision].randomElement(using: &generator)!
    case .withoutDepartures: state.revision
    }
  }

  private mutating func drag(_ id: WindowID, in state: CoreState) -> [Event]? {
    guard let frame = state.windows[id]?.frame else { return nil }
    func jitter() -> Double { Double(Int.random(in: -300...300, using: &generator)) }
    let dragged = Rect(
      x: frame.x + jitter(), y: frame.y + jitter(), width: max(1, frame.width + jitter()),
      height: max(1, frame.height + jitter()))
    return [
      .mouseButtonChanged(isPressed: true, location: frame.center),
      .windowFrameObserved(id, dragged, afterRevision: state.revision.next()),
      .mouseButtonChanged(isPressed: false, location: dragged.center),
    ]
  }

  private static func app(_ pid: ProcessID) -> App {
    App(pid: pid, bundleID: "com.example.\(pid.rawValue)", name: "App \(pid.rawValue)")
  }

  private static func info(_ window: Window) -> WindowInfo {
    WindowInfo(
      id: window.id, pid: window.pid, title: window.title, frame: window.frame,
      isMinimized: window.isMinimized, isNativeFullscreen: window.isNativeFullscreen)
  }
}

func checkInvariants(_ state: CoreState, effects: [Effect], context: String) {
  guard !state.monitors.isEmpty, state.readiness.isSessionActive else { return }
  let comment = Comment(rawValue: context)
  var seen: [WindowID: WorkspaceName] = [:]
  for name in state.workspaces.keys.sorted() {
    let space = state.workspaces[name]!
    for id in space.windows {
      #expect(seen.updateValue(name, forKey: id) == nil, comment)
      #expect(state.windows[id]?.workspace == name, comment)
      #expect((state.windows[id]?.kind == .floating) == space.floating.contains(id), comment)
    }
    #expect(Set(space.recentWindows) == Set(space.windows), comment)
    #expect(space.engine.isEmpty == space.engine.windows.isEmpty, comment)
    checkStructure(of: space, context: state.layoutContext(for: name), comment: comment)
    if state.isVisible(name), space.fullscreenWindow == nil,
      let monitor = state.monitor(of: name)
    {
      checkTiles(of: space, on: monitor, in: state, comment: comment)
    }
    if state.readiness.canManageWindows, !state.isAwaitingMonitors, state.isVisible(name),
      let monitor = state.monitor(of: name)
    {
      for id in space.engine.windows where state.isLaidOut(id) {
        guard case .frame(let placed)? = state.ledger.placement(of: id) else { continue }
        #expect(placed.intersects(monitor.frame), comment)
        #expect(
          !state.monitors.contains { $0.id != monitor.id && $0.frame.intersects(placed) },
          comment)
      }
    }
  }
  #expect(Set(seen.keys) == Set(state.windows.keys), comment)
  checkHiddenWindows(in: state, comment: comment)
  checkCovers(in: state, comment: comment)
  checkMenuBar(in: state, comment: comment)
  if let focused = state.focusedWindow {
    #expect(state.windows[focused]?.workspace == state.focusedWorkspace, comment)
    if state.windows[focused]?.kind == .tiling, state.isLaidOut(focused),
      state.workspaces[state.focusedWorkspace]?.fullscreenWindow == nil
    {
      #expect(state.frames(of: state.focusedWorkspace)[focused] != nil, comment)
    }
  }
  #expect(state.ledger.focus.recent.allSatisfy { state.windows[$0] != nil }, comment)
  #expect(state.ledger.focus.popupOpener.map { state.windows[$0] != nil } ?? true, comment)
  for monitor in state.monitors {
    let name = state.visibleWorkspaces[monitor.id]
    #expect(name.flatMap { state.workspaces[$0]?.monitor } == monitor.id, comment)
  }
  #expect(state.isVisible(state.focusedWorkspace), comment)
  for (name, space) in state.workspaces where !state.isVisible(name) {
    let home = state.assignedMonitor(of: name) ?? space.homeMonitor
    if let home, state.monitor(withID: home) != nil {
      #expect(space.monitor == home, "a hidden workspace is away from its monitor: \(comment)")
    }
  }
  for case .app(_, .place(let id, _, _)) in effects {
    #expect(state.windows[id] != nil, comment)
    #expect(!state.isAwaitingMonitors, "placed on monitors that may be gone: \(comment)")
  }
}

private func checkTiles(
  of space: Workspace, on monitor: Monitor, in state: CoreState, comment: Comment
) {
  let area = state.tilingArea(of: monitor)
  let frames = state.frames(of: space.name).filter { space.engine.contains($0.key) }.sorted {
    $0.key < $1.key
  }
  for (offset, entry) in frames.enumerated() {
    if space.layoutKind == .scroll {
      #expect(entry.value.maxX > area.minX && entry.value.minX < area.maxX, comment)
      #expect(
        !state.monitors.contains { $0.id != monitor.id && $0.frame.intersects(entry.value) },
        comment)
    } else {
      #expect(entry.value.minX >= area.minX && entry.value.maxX <= area.maxX, comment)
    }
    #expect(entry.value.minY >= area.minY && entry.value.maxY <= area.maxY, comment)
    if space.layoutKind != .scroll || state.monitors.count == 1 {
      for other in frames[(offset + 1)...] {
        #expect(!entry.value.intersects(other.value), comment)
      }
    }
  }
  guard state.readiness.canManageWindows, !state.isAwaitingMonitors, state.config.innerGap == 0,
    space.layoutKind != .scroll, !frames.isEmpty
  else { return }
  let bars = state.presentation.tabBars.map(\.frame).filter { area.contains($0.center) }
  let covered = (frames.map(\.value) + bars).reduce(0) { $0 + $1.width * $1.height }
  #expect(covered == area.width * area.height, "tiles leave a hole: \(comment)")
}

extension Rect {
  func overlap(with other: Rect) -> Double {
    let width = min(maxX, other.maxX) - max(minX, other.minX)
    let height = min(maxY, other.maxY) - max(minY, other.minY)
    return max(width, 0) * max(height, 0)
  }
}

private func checkHiddenWindows(in state: CoreState, comment: Comment) {
  guard state.readiness.canManageWindows, !state.isAwaitingMonitors else { return }
  for window in state.windows.values where state.isLaidOut(window) {
    guard case .hidden(let origin)? = state.ledger.placement(of: window.id),
      state.monitor(of: window.workspace) != nil
    else { continue }
    let hidden = Rect(origin: origin, size: window.frame.size)
    let shown = state.monitors.map { $0.frame.overlap(with: hidden) }.filter { $0 > 0 }
    #expect(shown == [1], "a hidden window shows more than its corner: \(comment)")
  }
}

private func checkMenuBar(in state: CoreState, comment: Comment) {
  let choice = state.config.menuBar.workspaces(monitorCount: state.monitors.count)
  guard !state.monitors.isEmpty, choice == .allByMonitor || choice == .allByName else { return }
  let status = state.presentation.status
  let listed = status.groups.flatMap(\.workspaces)
  let names = listed.map(\.name)
  let occupied = state.workspaces.filter { !$0.value.isEmpty }.keys
  let existing = Set(occupied).union(state.visibleWorkspaces.values)
    .union(state.config.persistentWorkspaces)
  #expect(Set(names).count == names.count, comment)
  #expect(Set(names) == existing, comment)
  #expect(listed.filter { $0.emphasis == .filled }.map(\.name) == [state.focusedWorkspace], comment)
  #expect(listed.allSatisfy { ($0.emphasis == .dimmed) == !$0.isVisible }, comment)
  guard choice == .allByMonitor else {
    #expect(status.groups.map(\.monitorName) == [nil], comment)
    #expect(names == names.sorted(), comment)
    #expect(
      listed.filter { $0.emphasis == .outlined }.map(\.name)
        == names.filter { state.isVisible($0) && $0 != state.focusedWorkspace }, comment)
    #expect(listed.allSatisfy { $0.scroll == nil }, comment)
    return
  }
  let monitorNames = state.monitors.count > 1 ? state.monitors.map(\.name) : [nil]
  #expect(status.groups.map(\.monitorName) == monitorNames, comment)
  #expect(status.groups.allSatisfy { !$0.workspaces.isEmpty }, comment)
  #expect(status.scroll == nil, comment)
  for workspace in listed where workspace.scroll != nil {
    #expect(workspace.isVisible, comment)
    #expect(workspace.scroll?.focusedColumn == nil || workspace.isFocused, comment)
  }
}

private func checkCovers(in state: CoreState, comment: Comment) {
  for cover in state.presentation.covers {
    guard let monitor = state.monitor(withID: cover.monitor) else {
      Issue.record("a cover on a missing monitor: \(comment)")
      continue
    }
    #expect(cover.frame.width == 1, comment)
    #expect(
      cover.frame.minX >= monitor.frame.minX && cover.frame.maxX <= monitor.frame.maxX, comment)
    for id in cover.windows {
      guard let window = state.windows[id],
        case .frame(let placed)? = state.ledger.placement(of: id)
      else {
        Issue.record("a cover over a window without a frame: \(comment)")
        continue
      }
      #expect(placed.intersects(cover.frame), comment)
      #expect(state.frames(of: window.workspace)[id] == nil, comment)
    }
  }
}

private func checkStructure(of space: Workspace, context: LayoutContext, comment: Comment) {
  switch space.layout {
  case .tree(let tree) where !context.settings.tree.normalizes:
    checkKeptTree(tree.root, comment: comment)
  case .tree(let tree):
    checkTree(tree.root, isRoot: true, alternates: true, comment: comment)
  case .dwindle(let tree):
    checkTree(tree.root, isRoot: true, alternates: false, comment: comment)
  case .bsp(let bsp):
    checkTree(bsp.root, isRoot: true, alternates: false, comment: comment)
  case .masterStack(let layout):
    #expect(Set(layout.windows).count == layout.tiles.count, comment)
    #expect(layout.tiles.allSatisfy { $0.weight > 0 }, comment)
    #expect((layout.count ?? 1) >= 1, comment)
    #expect(layout.size.map { (0.05...0.95).contains($0) } ?? true, comment)
    #expect(Set(layout.tree(context).windows) == Set(layout.windows), comment)
  case .scroll(let strip):
    #expect(strip.columns.allSatisfy { !$0.windows.isEmpty }, comment)
    #expect(strip.columns.allSatisfy { (0.05...1).contains($0.width) }, comment)
    #expect(strip.anchor.map { strip.column(of: $0) != nil } ?? true, comment)
  }
}

private func checkKeptTree(_ container: Container, comment: Comment) {
  for child in container.children {
    #expect(child.weight > 0, comment)
    if case .container(let nested) = child.node {
      #expect(!nested.children.isEmpty, comment)
      checkKeptTree(nested, comment: comment)
    }
  }
}

private func checkTree(_ container: Container, isRoot: Bool, alternates: Bool, comment: Comment) {
  if !isRoot {
    #expect(container.children.count > 1, comment)
  } else if container.children.count == 1, case .container = container.children[0].node {
    Issue.record("root wraps a single container: \(comment)")
  }
  if !alternates {
    #expect(container.children.count <= 2, comment)
    #expect(container.layout == .tiles, comment)
  }
  for child in container.children {
    #expect(child.weight > 0, comment)
    if case .container(let nested) = child.node {
      if alternates, !container.showsTabs, !nested.showsTabs {
        #expect(nested.orientation != container.orientation, comment)
      }
      checkTree(nested, isRoot: false, alternates: alternates, comment: comment)
    }
  }
}
