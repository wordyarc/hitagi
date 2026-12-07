import Testing

@testable import HitagiCore

struct TreeCommandTests {
  @Test func moveSwapsWithSiblingWindow() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("move left")
    #expect(state.tree() == "h[1 3 2]")
    #expect(state.focusedWindow == window(3))
  }

  @Test func moveAcrossOrientationCreatesImplicitContainer() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("move up")
    #expect(state.tree() == "v[3 h[1 2]]")
  }

  @Test func moveEntersSiblingContainerAndLeavesItAtTheEdge() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    #expect(state.tree() == "h[1 v[2 3]]")
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    try state.run("move right")
    #expect(state.tree() == "v[2 3 1]")
    try state.run("move left")
    #expect(state.tree() == "h[1 v[2 3]]")
  }

  @Test func joinWithLooksUpTheTreeForASiblingAlongTheDirection() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    #expect(state.tree() == "h[1 v[2 3]]")
    try state.run("join-with left")
    #expect(state.tree() == "h[v[1 3] 2]")
    #expect(state.focusedWindow == window(3))
  }

  @Test func joinWithEntersAContainerFoundUpTheTree() throws {
    var state = CoreState.make(windows: [1, 2, 3, 4])
    try state.run("join-with left")
    try state.run("focus --window-id 2")
    try state.run("join-with left")
    #expect(state.tree() == "h[v[1 2] v[3 4]]")
    try state.run("focus --window-id 4")
    try state.run("join-with left")
    #expect(state.tree() == "h[v[1 2 4] 3]")
  }

  @Test func moveOutOfNestedContainer() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    try state.run("move right")
    #expect(state.tree() == "h[1 2 3]")
  }

  @Test func focusFollowsTreeAndRecency() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    try state.run("focus left")
    #expect(state.focusedWindow == window(1))
    try state.run("focus right")
    #expect(state.focusedWindow == window(2))
    try state.run("focus down")
    #expect(state.focusedWindow == window(3))
  }

  @Test func swapExchangesWindowsButKeepsWeights() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("resize width 300")
    try state.run("swap left")
    #expect(state.tree() == "h[2 1]")
    #expect(state.focusedWindow == window(2))
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 700, height: 600))
    #expect(state.frame(of: 1) == Rect(x: 700, y: 0, width: 300, height: 600))
  }

  @Test func resizingAFullscreenWindowResizesItsTile() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("fullscreen")
    try state.run("resize width +100")
    try state.run("fullscreen")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 400, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 400, y: 0, width: 600, height: 600))
  }

  @Test func nextAndPreviousSkipWindowsOutOfTheLayout() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    state.send(.windowMinimizedChanged(window(2), isMinimized: true))
    try state.run("focus --window-id 1")
    try state.run("focus next")
    #expect(state.focusedWindow == window(3))
    try state.run("focus prev")
    #expect(state.focusedWindow == window(1))
  }

  @Test func orientationCyclesThroughTheGivenOrientations() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "v[1 2]")
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "h[1 2]")
    try state.run("orientation horizontal")
    #expect(state.tree() == "h[1 2]")
  }

  @Test func floatToggleRemovesWindowFromTree() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("float toggle")
    #expect(state.tree() == "h[1]")
    #expect(
      state.windows[window(2)]?.floatingFrame == Rect(x: 600, y: 200, width: 300, height: 200))
    try state.run("float")
    #expect(state.tree() == "h[1 2]")
    try state.run("float off")
    #expect(state.tree() == "h[1 2]")
  }

  @Test func floatingRestoresTheLastFloatingSizeWithinTheMonitor() throws {
    var state = CoreState.make(windows: [1])
    state.send(.windowCreated(info(2, frame: Rect(x: 0, y: 0, width: 900, height: 500))))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    let effects = try state.run("float on")
    let restored = Rect(x: 100, y: 50, width: 900, height: 500)
    #expect(state.windows[window(2)]?.floatingFrame == restored)
    #expect(placements(in: effects)[window(2)] == .frame(restored))
  }

  @Test func resizeRedistributesWeights() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("resize smart +100")
    #expect(state.frame(of: 3)?.width == 433)
    #expect(state.frame(of: 1)?.width == 284)
    try state.run("balance-sizes")
    #expect(state.frame(of: 3)?.width == 333)
  }

  @Test func flattenAndFullscreen() throws {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.outerGaps = Insets(all: 10) }, windows: [1, 2, 3])
    try state.run("join-with left")
    try state.run("flatten-workspace-tree")
    #expect(state.tree() == "h[1 2 3]")
    try state.run("fullscreen --no-outer-gaps")
    #expect(state.frame(of: 3) == Rect(x: 0, y: 0, width: 1000, height: 600))
    try state.run("fullscreen")
    #expect(state.frame(of: 3) == Rect(x: 663, y: 10, width: 327, height: 580))
  }

  @Test func closeEmitsEffectWithoutForgettingWindow() throws {
    var state = CoreState.make(windows: [1])
    let effects = try state.run("close")
    #expect(effects.contains(.app(pid, .close(window(1)))))
    #expect(state.windows[window(1)] != nil)
  }
}

struct WorkspaceCommandTests {
  @Test func switchingWorkspacesHidesAndShowsWindows() throws {
    var state = CoreState.make(windows: [1])
    let before = state.presentation
    let away = try state.run("workspace 2")
    #expect(placements(in: away)[window(1)] == .hidden(Point(x: 999, y: 599)))
    #expect(
      state.presentation.changes(since: before) == [
        .workspaceFocused("2"), .windowFocused(nil),
      ])
    state.send(.windowCreated(info(2)))
    let back = try state.run("workspace-back-and-forth")
    #expect(state.focusedWorkspace == "1")
    #expect(placements(in: back)[window(1)] == .frame(Rect(x: 0, y: 0, width: 1000, height: 600)))
    #expect(placements(in: back)[window(2)] == .hidden(Point(x: 999, y: 599)))
    #expect(back.contains(.app(pid, .focus(window(1), state.revision))))
  }

  @Test func emptyWorkspacesAreCollected() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    try state.run("workspace 3")
    #expect(state.workspaces.keys.sorted() == ["1", "3"])
  }

  @Test func autoBackAndForthReturnsToPreviousWorkspace() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    try state.run("workspace 2 --auto-back-and-forth")
    #expect(state.focusedWorkspace == "1")
  }

  @Test func nextAndPreviousUseNaturalOrder() throws {
    let config = gaplessConfig.with {
      $0.workspaces = ["1", "2", "10"].map { WorkspaceSettings(name: $0, isPersistent: true) }
    }
    var state = CoreState.make(config: config)
    try state.run("workspace next")
    #expect(state.focusedWorkspace == "2")
    try state.run("workspace next")
    #expect(state.focusedWorkspace == "10")
    try state.run("workspace next")
    #expect(state.focusedWorkspace == "10")
    try state.run("workspace next --wrap-around")
    #expect(state.focusedWorkspace == "1")
  }

  @Test func nextAndPreviousStayOnTheFocusedMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("workspace 3")
    state.open(2)
    try state.run("workspace prev")
    #expect(state.focusedWorkspace == "1")
    try state.run("workspace prev --wrap-around")
    #expect(state.focusedWorkspace == "3")
  }

  @Test func aWindowSentToAnotherWorkspaceIsFocusedThere() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("workspace 3")
    state.open(3)
    try state.run("workspace 1")
    try state.run("move-to-workspace 3")
    try state.run("workspace 3")
    #expect(state.focusedWindow == window(2))
  }

  @Test func moveToWorkspaceWithAndWithoutFollowing() throws {
    var state = CoreState.make(windows: [1, 2])
    let effects = try state.run("move-to-workspace 3")
    #expect(state.windows[window(2)]?.workspace == "3")
    #expect(state.focusedWorkspace == "1")
    #expect(state.focusedWindow == window(1))
    #expect(placements(in: effects)[window(2)] == .hidden(Point(x: 999, y: 599)))
    try state.run("move-to-workspace 3 --focus-follows-window")
    #expect(state.focusedWorkspace == "3")
    #expect(state.tree("3") == "h[2 1]")
  }
}

struct MonitorTests {
  @Test func eachMonitorGetsAVisibleWorkspace() {
    let state = CoreState.make(monitors: [rightMonitor, mainMonitor])
    #expect(state.monitors.map(\.id) == [mainMonitor.id, rightMonitor.id])
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "2"])
  }

  @Test func existingWindowsLandOnTheirMonitor() {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    state.send(.appSnapshot(pid, [info(1, frame: Rect(x: 1200, y: 100, width: 300, height: 300))]))
    #expect(state.windows[window(1)]?.workspace == "2")
  }

  @Test func windowsOffEveryMonitorJoinTheNearestOne() {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    state.send(.appSnapshot(pid, [info(1, frame: Rect(x: 1900, y: 700, width: 300, height: 200))]))
    #expect(state.windows[window(1)]?.workspace == "2")
  }

  @Test func focusAndMoveCrossMonitors() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus right")
    #expect(state.focusedWorkspace == "2")
    try state.run("focus-monitor left")
    try state.run("move right")
    #expect(state.windows[window(1)]?.workspace == "2")
    #expect(state.focusedWorkspace == "2")
    #expect(state.frame(of: 1) == Rect(x: 1000, y: 0, width: 800, height: 600))
  }

  @Test func focusLeavesEmptyWorkspaceForNeighbouringMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    state.send(.appSnapshot(pid, [info(1, frame: Rect(x: 1200, y: 100, width: 300, height: 300))]))
    #expect(state.focusedWindow == nil)
    try state.run("focus right")
    #expect(state.focusedWorkspace == "2")
    try state.run("focus-monitor left")
    try state.run("focus --window-id 1")
    #expect(state.focusedWindow == window(1))
  }

  @Test func moveWorkspaceToMonitorLeavesReplacementBehind() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("move-workspace-to-monitor right")
    #expect(state.visibleWorkspaces[rightMonitor.id] == "1")
    #expect(state.visibleWorkspaces[mainMonitor.id] == "3")
    #expect(state.focusedWorkspace == "1")
    #expect(state.frame(of: 1) == Rect(x: 1000, y: 0, width: 800, height: 600))
  }

  @Test func theFocusedWorkspaceOutlivesItsMonitorAndReturnsWithIt() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    state.send(.windowCreated(info(1)))
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(2)))
    let unplugged = state.send(.monitorsChanged([mainMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "2"])
    #expect(state.focusedWorkspace == "2")
    #expect(
      placements(in: unplugged)[window(2)] == .frame(Rect(x: 0, y: 0, width: 1000, height: 600)))
    let replugged = state.send(.monitorsChanged([mainMonitor, rightMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "2"])
    #expect(state.focusedWorkspace == "2")
    #expect(
      placements(in: replugged)[window(2)] == .frame(Rect(x: 1000, y: 0, width: 800, height: 600)))
    #expect(
      placements(in: replugged)[window(1)] == .frame(Rect(x: 0, y: 0, width: 1000, height: 600)))
  }

  @Test func aReconnectedMonitorShowsTheWorkspaceItShowedBefore() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    try state.run("workspace 3")
    state.open(3)
    try state.run("focus-monitor left")
    state.send(.monitorsChanged([mainMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1"])
    state.send(.monitorsChanged([mainMonitor, rightMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "3"])
  }

  @Test func aWorkspaceShownElsewhereReturnsWithItsMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    try state.run("focus-monitor left")
    state.send(.monitorsChanged([mainMonitor]))
    try state.run("workspace 2")
    #expect(state.visibleWorkspaces == [mainMonitor.id: "2"])
    state.send(.monitorsChanged([mainMonitor, rightMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "2"])
    #expect(state.focusedWorkspace == "2")
  }

  @Test func hiddenWorkspacesGoBackToTheirReconnectedMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    try state.run("workspace 3")
    state.open(3)
    try state.run("workspace 2")
    try state.run("focus-monitor left")
    state.send(.monitorsChanged([mainMonitor]))
    try state.run("workspace 3")
    state.send(.monitorsChanged([mainMonitor, rightMonitor]))
    #expect(state.visibleWorkspaces == [mainMonitor.id: "3", rightMonitor.id: "2"])
    try state.run("workspace 1")
    #expect(state.workspaces["3"]?.monitor == rightMonitor.id)
    try state.run("workspace 3")
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "3"])
  }

  @Test func configAssignmentsApplyWhenTheirMonitorConnects() throws {
    let config = gaplessConfig.with {
      $0.workspaces = [
        WorkspaceSettings(name: "web", monitor: .secondary),
        WorkspaceSettings(name: "chat", monitor: .secondary, isPersistent: true),
      ]
    }
    var state = CoreState.make(config: config, windows: [1])
    try state.run("workspace web")
    state.open(2)
    state.send(.monitorsChanged([mainMonitor, rightMonitor]))
    #expect(state.workspaces["chat"]?.monitor == rightMonitor.id)
    #expect(state.visibleWorkspaces == [mainMonitor.id: "web", rightMonitor.id: "chat"])
    try state.run("workspace 1")
    #expect(state.workspaces["web"]?.monitor == rightMonitor.id)
    try state.run("workspace web")
    #expect(state.visibleWorkspaces == [mainMonitor.id: "1", rightMonitor.id: "web"])
  }

  static let assignedWeb = gaplessConfig.with {
    $0.workspaces = [WorkspaceSettings(name: "web", monitor: .secondary)]
  }

  @Test(arguments: [
    [Event.configLoaded(assignedWeb)],
    [.monitorsChanged([mainMonitor]), .monitorsChanged([mainMonitor, rightMonitor])],
  ])
  func movingAnAssignedWorkspaceHoldsUntilMonitorsOrConfigChange(_ change: [Event]) throws {
    var state = CoreState.make(
      config: Self.assignedWeb, monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("workspace web")
    state.open(2)
    try state.run("move-workspace-to-monitor left")
    try state.run("workspace 1")
    #expect(state.workspaces["web"]?.monitor == mainMonitor.id)
    for event in change {
      state.send(event)
    }
    #expect(state.workspaces["web"]?.monitor == rightMonitor.id)
  }

  @Test(arguments: [LayoutKind.tree, .scroll], ["move right", "move-to-monitor right"])
  func aWindowCrossingToAMonitorEntersAtItsNearSide(layout: LayoutKind, command: String) throws {
    let config = gaplessConfig.with { $0.layout.defaultKind = layout }
    var state = CoreState.make(config: config, monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    state.open(3)
    try state.run("focus --window-id 1")
    try state.run(command)
    #expect(state.workspaces["2"]?.engine.windows == [window(1), window(2), window(3)])
    #expect(state.frames(of: "2")[window(1)]?.minX == rightMonitor.visibleFrame.minX)
  }

  @Test func workspacesOpenOnTheMonitorTheConfigAssigns() throws {
    let config = gaplessConfig.with {
      $0.workspaces = [
        WorkspaceSettings(name: "web", monitor: .secondary),
        WorkspaceSettings(name: "mail", monitor: .name("EXTERN")),
        WorkspaceSettings(name: "chat", monitor: .index(2)),
        WorkspaceSettings(name: "home", monitor: .main),
      ]
    }
    var state = CoreState.make(config: config, monitors: [mainMonitor, rightMonitor])
    for name: WorkspaceName in ["web", "mail", "chat"] {
      try state.run("focus-monitor left")
      try state.run("workspace \(name)")
      #expect(state.visibleWorkspaces[rightMonitor.id] == name)
    }
    try state.run("workspace home")
    #expect(state.visibleWorkspaces[mainMonitor.id] == "home")

    var single = CoreState.make(config: config)
    try single.run("workspace web")
    #expect(single.visibleWorkspaces == [mainMonitor.id: "web"])
  }

  @Test func focusMonitorFindsMonitorsByIndexOrName() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    try state.run("focus-monitor 2")
    #expect(state.focusedWorkspace == "2")
    try state.run("focus-monitor built-in")
    #expect(state.focusedWorkspace == "1")
    try state.run("focus-monitor right")
    #expect(state.focusedWorkspace == "2")
  }

  @Test func swappingAtTheEdgeExchangesTilesAcrossMonitors() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    try state.run("focus --window-id 1")
    let effects = try state.run("swap right")
    #expect(state.windows[window(1)]?.workspace == "2")
    #expect(state.windows[window(2)]?.workspace == "1")
    #expect(state.focusedWindow == window(1))
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 1000, y: 0, width: 800, height: 600)),
        window(2): .frame(Rect(x: 0, y: 0, width: 1000, height: 600)),
      ])
  }

  @Test func displayChangesPlaceEveryWindowAgain() {
    var state = CoreState.make(windows: [1, 2])
    let unchanged = state.send(.monitorsChanged([mainMonitor]))
    #expect(
      placements(in: unchanged) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(2): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
      ])
    let larger = Monitor(
      id: mainMonitor.id, name: mainMonitor.name, frame: Rect(x: 0, y: 0, width: 1200, height: 800),
      visibleFrame: Rect(x: 0, y: 25, width: 1200, height: 775), isMain: true)
    let resized = state.send(.monitorsChanged([larger]))
    #expect(
      placements(in: resized) == [
        window(1): .frame(Rect(x: 0, y: 25, width: 600, height: 775)),
        window(2): .frame(Rect(x: 600, y: 25, width: 600, height: 775)),
      ])
  }

  @Test func floatingWindowsScaleWithTheirMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    state.send(
      .windowCreated(
        info(1, frame: Rect(x: 700, y: 400, width: 300, height: 200), subrole: "AXDialog")))
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    try state.run("move-to-monitor right")
    #expect(
      state.windows[window(1)]?.floatingFrame == Rect(x: 1500, y: 400, width: 300, height: 200))
  }
}

struct MissingTargetTests {
  @Test(arguments: [
    ("focus --window-id 99", CommandError.noWindow(WindowID(rawValue: 99))),
    ("workspace-back-and-forth", .noPreviousWorkspace),
    ("workspace 1 --auto-back-and-forth", .noPreviousWorkspace),
    ("focus-monitor 2", .noMonitor),
    ("focus-monitor right", .noMonitor),
    ("move-to-monitor right", .noMonitor),
    ("mode resize", .unknownMode("resize")),
  ])
  func commandsWithoutATargetFailAndChangeNothing(_ text: String, _ error: CommandError) throws {
    var state = CoreState.make(windows: [1, 2])
    let before = state
    let id = RequestID(rawValue: 1)
    let effects = state.send(.command(CommandRequest(id: id, commands: try Command.parse(text))))
    #expect(effects == [.reply(id, .failure(error))])
    #expect(state.workspaces == before.workspaces)
    #expect(state.windows == before.windows)
    #expect(state.focusedWorkspace == before.focusedWorkspace)
    #expect(state.focusedWindow == before.focusedWindow)
  }
}

struct ModeTests {
  @Test func hotkeysRunBindingsOfTheCurrentMode() {
    var state = CoreState.make(windows: [1, 2])
    let entered = state.send(.hotkeyPressed(Hotkey([.option, .shift], .semicolon)))
    #expect(state.mode == "service")
    #expect(
      entered.contains(.registerHotkeys(gaplessConfig.bindings(in: "service").map(\.hotkey))))
    state.send(.hotkeyPressed(Hotkey([], .f)))
    #expect(state.mode == ModeName.main)
    #expect(state.workspaces[state.focusedWorkspace]?.fullscreenWindow == window(2))
  }

  @Test func startupCommandsRunOnceAndExecSpawns() {
    let config = gaplessConfig.with { $0.startupCommands = [.exec("open -a Terminal")] }
    var state = CoreState(config: config)
    #expect(state.send(.configLoaded(config)).contains(.spawn("open -a Terminal")))
    #expect(!state.send(.configLoaded(config)).contains(.spawn("open -a Terminal")))
  }
}
