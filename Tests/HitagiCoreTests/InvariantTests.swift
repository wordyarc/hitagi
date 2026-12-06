import Testing

@testable import HitagiCore

struct InvariantTests {
  static let commands = [
    "focus left", "focus right", "focus up", "focus down",
    "move left", "move right", "move up", "move down",
    "swap left", "swap down", "join-with right", "join-with up",
    "orientation horizontal vertical", "float toggle", "layout dwindle master tree", "promote",
    "focus next", "focus prev", "move next", "move prev",
    "resize smart +50", "resize smart-opposite -70", "balance-sizes", "flatten-workspace-tree",
    "fullscreen", "master-size +10%", "master-size 20%", "master-count +1", "master-count -1",
    "workspace 1", "workspace 2", "workspace 3", "workspace next --wrap-around",
    "workspace-back-and-forth",
    "move-to-workspace 2", "move-to-workspace 3 --focus-follows-window",
    "focus-monitor next --wrap-around", "move-workspace-to-monitor next --wrap-around",
    "move-to-monitor next", "enable toggle", "layout scroll tree", "consume-or-expel left",
    "consume-or-expel right", "column-width next", "column-width -20%", "center-column",
    "split vertical", "split toggle", "container-layout tabbed stacked tiles", "focus parent",
    "focus child",
  ]

  @Test(arguments: LayoutKind.allCases, 1...12)
  func randomSessionsKeepInvariants(layout: LayoutKind, seed: UInt64) throws {
    var generator = SeededGenerator(state: seed)
    var state = CoreState.make(
      config: Config.default.with {
        $0.innerGap = 6
        $0.outerGaps = Insets(all: 10)
        $0.layout.defaultKind = layout
        $0.layout.master.count = Int(seed % 3) + 1
        $0.layout.tree.normalizes = seed.isMultiple(of: 2)
      },
      monitors: [mainMonitor])
    var nextWindow: UInt32 = 1
    for step in 0..<300 {
      let known = state.windows.keys.sorted()
      let event: Event
      switch Int.random(in: 0..<20, using: &generator) {
      case 0..<3:
        let subrole =
          Int.random(in: 0..<6, using: &generator) == 0 ? "AXDialog" : "AXStandardWindow"
        event = .windowCreated(info(nextWindow, subrole: subrole))
        nextWindow += 1
      case 3 where !known.isEmpty:
        event = .windowDestroyed(known.randomElement(using: &generator)!)
      case 4 where !known.isEmpty:
        event = .focusObserved(
          pid, known.randomElement(using: &generator)!, afterRevision: state.revision)
      case 5 where !known.isEmpty:
        let id = known.randomElement(using: &generator)!
        event = .windowMinimizedChanged(id, isMinimized: state.windows[id]?.isMinimized == false)
      case 6:
        event = .monitorsChanged(
          Bool.random(using: &generator) ? [mainMonitor, rightMonitor] : [mainMonitor])
      case 7:
        event = .appHiddenChanged(pid, isHidden: state.apps[pid]?.isHidden == false)
      case 8 where !known.isEmpty:
        let id = known.randomElement(using: &generator)!
        let frame = state.windows[id]!.frame
        func jitter() -> Double { Double(Int.random(in: -300...300, using: &generator)) }
        let dragged = Rect(
          x: frame.x + jitter(), y: frame.y + jitter(), width: max(1, frame.width + jitter()),
          height: max(1, frame.height + jitter()))
        state.send(.mouseButtonChanged(isPressed: true, location: frame.center))
        state.send(.windowFrameObserved(id, dragged, afterRevision: state.revision))
        event = .mouseButtonChanged(isPressed: false, location: dragged.center)
      default:
        let text = Self.commands.randomElement(using: &generator)!
        event = .command(CommandRequest(commands: try Command.parse(text)))
      }
      let effects = state.send(event)
      check(state, effects: effects, context: "seed \(seed), step \(step), event \(event)")
      let echo = state.send(.windowTitleChanged(WindowID(rawValue: .max), ""))
      #expect(echo.isEmpty, "diff isn't stable: seed \(seed), step \(step)")
    }
  }

  func check(_ state: CoreState, effects: [Effect], context: String) {
    let comment = Comment(rawValue: context)
    var seen: [WindowID: String] = [:]
    for name in state.workspaces.keys.sorted() {
      let space = state.workspaces[name]!
      for id in space.windows {
        #expect(seen.updateValue(name, forKey: id) == nil, comment)
        #expect(state.windows[id]?.workspace == name, comment)
        #expect((state.windows[id]?.kind == .floating) == space.floating.contains(id), comment)
      }
      #expect(Set(space.recentWindows) == Set(space.windows), comment)
      checkStructure(of: space, normalizes: state.config.layout.tree.normalizes, comment: comment)
      if state.isVisible(name), space.fullscreenWindow == nil,
        let monitor = state.monitor(of: name)
      {
        let area = state.tilingArea(of: monitor)
        let frames = state.frames(of: name).filter { space.tiling.contains($0.key) }.sorted {
          $0.key < $1.key
        }
        for (offset, entry) in frames.enumerated() {
          if space.layout == .scroll {
            #expect(entry.value.maxX > area.minX && entry.value.minX < area.maxX, comment)
            #expect(
              !state.monitors.contains { $0.id != monitor.id && $0.frame.intersects(entry.value) },
              comment)
          } else {
            #expect(entry.value.minX >= area.minX && entry.value.maxX <= area.maxX, comment)
          }
          #expect(entry.value.minY >= area.minY && entry.value.maxY <= area.maxY, comment)
          if space.layout != .scroll || state.monitors.count == 1 {
            for other in frames[(offset + 1)...] {
              #expect(!entry.value.intersects(other.value), comment)
            }
          }
        }
      }
      if state.canManageWindows, state.isVisible(name), let monitor = state.monitor(of: name) {
        for id in space.tiling.windows where state.isLaidOut(id) {
          guard case .frame(let placed)? = state.windows[id]?.requested else { continue }
          #expect(placed.intersects(monitor.frame), comment)
          #expect(
            !state.monitors.contains { $0.id != monitor.id && $0.frame.intersects(placed) },
            comment)
        }
      }
    }
    #expect(Set(seen.keys) == Set(state.windows.keys), comment)
    for cover in state.announcedCovers {
      guard let monitor = state.monitor(withID: cover.monitor) else {
        Issue.record("a cover on a missing monitor: \(comment)")
        continue
      }
      #expect(cover.frame.width == 1, comment)
      #expect(
        cover.frame.minX >= monitor.frame.minX && cover.frame.maxX <= monitor.frame.maxX, comment)
      for id in cover.windows {
        guard let window = state.windows[id], case .frame(let placed)? = window.requested else {
          Issue.record("a cover over a window without a frame: \(comment)")
          continue
        }
        #expect(placed.intersects(cover.frame), comment)
        #expect(state.frames(of: window.workspace)[id] == nil, comment)
      }
    }
    if let focused = state.focusedWindow {
      #expect(state.windows[focused]?.workspace == state.focusedWorkspace, comment)
      if state.windows[focused]?.kind == .tiling, state.isLaidOut(focused),
        state.workspaces[state.focusedWorkspace]?.fullscreenWindow == nil
      {
        #expect(state.frames(of: state.focusedWorkspace)[focused] != nil, comment)
      }
    }
    for monitor in state.monitors {
      let name = state.visibleWorkspaces[monitor.id]
      #expect(name.flatMap { state.workspaces[$0]?.monitor } == monitor.id, comment)
    }
    #expect(state.isVisible(state.focusedWorkspace), comment)
    for case .place(let id, _, _, _) in effects {
      #expect(state.windows[id] != nil, comment)
    }
  }

  func checkStructure(of space: Workspace, normalizes: Bool, comment: Comment) {
    switch space.tiling {
    case .tree(let tree) where tree.style == .tree && !normalizes:
      checkKeptTree(tree.root, comment: comment)
    case .tree(let tree):
      checkStructure(of: tree, comment: comment)
    case .strip(let strip):
      #expect(strip.columns.allSatisfy { !$0.windows.isEmpty }, comment)
      #expect(strip.columns.allSatisfy { (0.05...1).contains($0.width) }, comment)
      #expect(strip.anchor.map { strip.column(of: $0) != nil } ?? true, comment)
    }
  }

  func checkStructure(of tree: TreeLayout, comment: Comment) {
    switch tree.style {
    case .tree:
      checkTree(tree.root, isRoot: true, alternates: true, comment: comment)
    case .dwindle:
      checkTree(tree.root, isRoot: true, alternates: false, comment: comment)
    case .master:
      #expect(tree.root.children.count == 2, comment)
      #expect(tree.root.orientation == tree.master.position.orientation, comment)
      #expect((tree.master.count ?? 1) >= 1, comment)
      for child in tree.root.children {
        #expect(child.weight > 0, comment)
        guard case .container(let area) = child.node else {
          Issue.record("a master area isn't a container: \(comment)")
          continue
        }
        #expect(area.orientation == tree.root.orientation.opposite, comment)
        for leaf in area.children {
          guard case .window = leaf.node else {
            Issue.record("a master area nests a container: \(comment)")
            continue
          }
        }
      }
    }
  }

  func checkKeptTree(_ container: Container, comment: Comment) {
    for child in container.children {
      #expect(child.weight > 0, comment)
      if case .container(let nested) = child.node {
        #expect(!nested.children.isEmpty, comment)
        checkKeptTree(nested, comment: comment)
      }
    }
  }

  func checkTree(_ container: Container, isRoot: Bool, alternates: Bool, comment: Comment) {
    if !isRoot {
      #expect(container.children.count > 1, comment)
    } else if container.children.count == 1, case .container = container.children[0].node {
      Issue.record("root wraps a single container: \(comment)")
    }
    if !alternates {
      #expect(container.children.count <= 2, comment)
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
}
