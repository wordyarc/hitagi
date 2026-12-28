import Testing

@testable import HitagiCore

private let tallMonitor = Monitor(
  id: MonitorID(rawValue: "tall"),
  name: "Portrait",
  frame: Rect(x: 0, y: 0, width: 600, height: 1000),
  visibleFrame: Rect(x: 0, y: 0, width: 600, height: 1000),
  isMain: true
)

private func config(_ layout: LayoutKind, _ change: (inout Config) -> Void = { _ in }) -> Config {
  gaplessConfig.with {
    $0.layout.defaultKind = layout
    change(&$0)
  }
}

struct DwindleTests {
  @Test func eachWindowSplitsTheFocusedOneAlongItsLongerSide() {
    let state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3, 4])
    #expect(state.tree() == "h[1 v[2 h[3 4]]]")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 500, y: 0, width: 500, height: 300))
    #expect(state.frame(of: 4) == Rect(x: 750, y: 300, width: 250, height: 300))
  }

  @Test func newWindowsCanGoBeforeTheFocusedOne() {
    let state = CoreState.make(
      config: config(.dwindle) { $0.layout.dwindle.placesNewWindowFirst = true },
      windows: [1, 2, 3])
    #expect(state.tree() == "h[v[3 2] 1]")
  }

  @Test func tallMonitorsSplitTopToBottomFirst() {
    let state = CoreState.make(config: config(.dwindle), monitors: [tallMonitor], windows: [1, 2])
    #expect(state.tree() == "v[1 2]")
  }

  @Test func closingAWindowGivesItsSpaceToItsSibling() {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    state.send(.windowDestroyed(window(2)))
    #expect(state.tree() == "h[1 3]")
  }

  @Test func movingAlongTheSplitSwapsSides() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2])
    try state.run("move left")
    #expect(state.tree() == "h[2 1]")
    #expect(state.focusedWindow == window(2))
  }

  @Test func movingAcrossASplitKeepsTheOtherCoordinate() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    try state.run("move left")
    #expect(state.tree() == "h[v[1 3] 2]")
    try state.run("move right")
    #expect(state.tree() == "h[1 v[2 3]]")
    try state.run("move up")
    #expect(state.tree() == "h[1 v[3 2]]")
  }

  @Test func movingOffTheEdgeGoesToTheNextMonitor() throws {
    var state = CoreState.make(
      config: config(.dwindle), monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("move right")
    #expect(state.windows[window(2)]?.workspace == state.visibleWorkspaces[rightMonitor.id])
    #expect(state.tree("1") == "h[1]")
  }

  @Test func orientationTurnsOnlyTheFocusedSplit() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "h[1 h[2 3]]")
  }

  @Test func layoutSpecificCommandsExplainWhichLayoutTheyNeed() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2])
    #expect(
      try state.result(of: "join-with left")
        == .failure(.needsLayout(command: "join-with", layout: .tree, current: .dwindle)))
    #expect(
      try state.result(of: "master-count +1")
        == .failure(.needsLayout(command: "master-count", layout: .masterStack, current: .dwindle)))
  }

  @Test func promoteSwapsWithTheFirstWindow() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    try state.run("promote")
    #expect(state.tree() == "h[3 v[2 1]]")
    #expect(state.focusedWindow == window(3))
    try state.run("promote")
    #expect(state.tree() == "h[2 v[3 1]]")
    #expect(state.focusedWindow == window(2))
  }

  @Test func hotkeysRunTheRestOfTheirCommandsAfterOneDoesNothing() {
    let hotkey = Hotkey([.option, .shift], .h)
    var state = CoreState.make(
      config: config(.dwindle) {
        $0.modes = [
          BindingMode(
            name: ModeName.main,
            bindings: [Keybinding(hotkey, [.tree(.joinWith(.left)), .mode("x")])]),
          BindingMode(name: "x", bindings: []),
        ]
      },
      windows: [1, 2])
    let effects = state.send(.hotkeyPressed(hotkey))
    #expect(state.mode == "x")
    #expect(
      effects.contains(
        .hotkeyFailed(
          hotkey, .needsLayout(command: "join-with", layout: .tree, current: .dwindle))))
  }

  @Test func droppingAWindowSplitsTheTileUnderThePointer() throws {
    var state = CoreState.make(
      config: config(.dwindle), monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(3)))
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 1400, y: 300)))
    state.send(
      .windowFrameObserved(
        window(3), Rect(x: 300, y: 0, width: 800, height: 600), afterRevision: state.revision))
    state.send(.mouseButtonChanged(isPressed: false, location: Point(x: 510, y: 590)))
    #expect(state.tree("1") == "h[1 v[2 3]]")
  }
}

struct BSPTests {
  @Test func aWideTileSplitsVerticallyAtTheSecondLevel() throws {
    let rect = Rect(x: 0, y: 0, width: 2400, height: 600)
    let wide = Monitor(
      id: mainMonitor.id, name: "Wide", frame: rect, visibleFrame: rect, isMain: true)
    var state = CoreState.make(config: config(.bsp), monitors: [wide], windows: [1, 2, 3, 4])
    #expect(state.tree() == "h[1 v[2 h[3 4]]]")
    #expect(state.frame(of: 2) == Rect(x: 1200, y: 0, width: 1200, height: 300))
    #expect(state.frame(of: 4) == Rect(x: 1800, y: 300, width: 600, height: 300))
    let original = state.frames(of: "1")
    try state.run("layout bsp dwindle")
    #expect(state.workspaces["1"]?.layoutKind == .dwindle)
    #expect(state.tree() == "h[1 h[2 h[3 4]]]")
    try state.run("layout bsp dwindle")
    #expect(state.workspaces["1"]?.layoutKind == .bsp)
    #expect(state.frames(of: "1") == original)
    #expect(state.focusedWindow == window(4))
  }

  @Test func portraitSplitsStartVerticallyAndRespectInsertionOrder() {
    let state = CoreState.make(
      config: config(.bsp) { $0.layout.bsp.placesNewWindowFirst = true },
      monitors: [tallMonitor], windows: [1, 2, 3])
    #expect(state.tree() == "v[h[3 2] 1]")
    #expect(state.frame(of: 3) == Rect(x: 0, y: 0, width: 300, height: 500))
  }

  @Test func minimizedBranchesDoNotCountTowardsSplitDepth() throws {
    var state = CoreState.make(config: config(.bsp), windows: [1, 2])
    state.send(.windowMinimizedChanged(window(1), isMinimized: true))
    state.open(3)
    #expect(state.tree() == "h[1 h[2 3]]")
    #expect(state.frame(of: 3) == Rect(x: 500, y: 0, width: 500, height: 600))
    try state.run("layout tree; layout bsp")
    #expect(state.tree() == "h[1 h[2 3]]")
    state.send(.windowMinimizedChanged(window(1), isMinimized: false))
    #expect(state.frame(of: 3) == Rect(x: 750, y: 0, width: 250, height: 600))
  }

  @Test func movingSwapsLeavesAndKeepsTheSplitRatios() throws {
    var state = CoreState.make(config: config(.bsp), windows: [1, 2, 3])
    try state.run("resize height +50; move left")
    #expect(state.tree() == "h[3 v[2 1]]")
    #expect(state.focusedWindow == window(3))
    #expect(state.frame(of: 1)?.height == 350)
    try state.run("focus right; focus up")
    #expect(state.focusedWindow == window(2))
    try state.run("balance-sizes")
    #expect(state.frame(of: 1)?.height == 300)
  }

  @Test func splittingAndClosingALeafKeepItsParentsShare() throws {
    var state = CoreState.make(config: config(.bsp), windows: [1, 2, 3])
    try state.run("focus left; resize width +200")
    state.open(4)
    #expect(state.tree() == "h[v[1 4] v[2 3]]")
    #expect(state.frame(of: 4)?.width == 700)
    try state.run("orientation horizontal")
    #expect(state.tree() == "h[h[1 4] v[2 3]]")
    state.send(.windowDestroyed(window(1)))
    #expect(state.tree() == "h[4 v[2 3]]")
    #expect(state.frame(of: 4) == Rect(x: 0, y: 0, width: 700, height: 600))
    state.send(.windowDestroyed(window(4)))
    #expect(state.tree() == "v[2 3]")
  }

  @Test func aDropUsesTheUpcomingSplitAxisAndOverridesInsertionOrder() throws {
    var state = CoreState.make(
      config: config(.bsp), monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("resize width +200; focus-monitor right")
    state.open(3)
    state.drag(3, to: Rect(x: 300, y: 0, width: 800, height: 600), droppingAt: Point(x: 950, y: 10))
    #expect(state.tree("1") == "h[1 v[3 2]]")
    #expect(state.frame(of: 3) == Rect(x: 300, y: 0, width: 700, height: 300))
  }
}

struct MasterStackTests {
  @Test func theFirstWindowIsTheMasterAndTheRestStack() {
    let state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    #expect(state.tree() == "h[v[1] v[2 3]]")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 550, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 550, y: 0, width: 450, height: 300))
    #expect(state.frame(of: 3) == Rect(x: 550, y: 300, width: 450, height: 300))
  }

  @Test func aLoneWindowFillsTheMonitor() {
    let state = CoreState.make(config: config(.masterStack), windows: [1])
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 1000, height: 600))
  }

  @Test func newWindowsCanTakeTheMasterArea() {
    let state = CoreState.make(
      config: config(.masterStack) { $0.layout.masterStack.placesNewWindowInMaster = true },
      windows: [1, 2, 3])
    #expect(state.tree() == "h[v[3] v[2 1]]")
  }

  @Test func theMasterAreaFollowsPositionCountAndShape() {
    let right = CoreState.make(
      config: config(.masterStack) {
        $0.layout.masterStack.position = .right
        $0.layout.masterStack.count = 2
      },
      windows: [1, 2, 3])
    #expect(right.tree() == "h[v[3] v[1 2]]")
    #expect(right.frame(of: 1) == Rect(x: 450, y: 0, width: 550, height: 300))
    let tall = CoreState.make(
      config: config(.masterStack), monitors: [tallMonitor], windows: [1, 2, 3])
    #expect(tall.tree() == "v[h[1] h[2 3]]")
  }

  @Test func promotePushesTheWindowToTheTopLikeZoomInDwm() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3, 4])
    try state.run("focus --window-id 3")
    try state.run("promote")
    #expect(state.tree() == "h[v[3] v[1 2 4]]")
    #expect(state.focusedWindow == window(3))
    try state.run("promote")
    #expect(state.tree() == "h[v[1] v[3 2 4]]")
    #expect(state.focusedWindow == window(1))
  }

  @Test func promoteLeavesWindowsOutOfTheLayoutInTheirPlaces() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3, 4])
    state.send(.windowMinimizedChanged(window(2), isMinimized: true))
    try state.run("focus --window-id 4")
    try state.run("promote")
    state.send(.windowMinimizedChanged(window(2), isMinimized: false))
    #expect(state.tree() == "h[v[4] v[2 1 3]]")
  }

  @Test func theNextWindowStandsInForAMissingMaster() {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    state.send(.windowMinimizedChanged(window(1), isMinimized: true))
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 550, height: 600))
    #expect(state.frame(of: 3) == Rect(x: 550, y: 0, width: 450, height: 600))
    state.send(.windowMinimizedChanged(window(1), isMinimized: false))
    #expect(state.tree() == "h[v[1] v[2 3]]")
    state.send(.windowDestroyed(window(1)))
    #expect(state.tree() == "h[v[2] v[3]]")
  }

  @Test func resizingTheMasterChangesItsShareUntilBalanced() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2])
    try state.run("focus left")
    try state.run("resize width +50")
    #expect(state.frame(of: 1)?.width == 600)
    state.send(.windowCreated(info(3)))
    #expect(state.frame(of: 1)?.width == 600)
    try state.run("balance-sizes")
    #expect(state.frame(of: 1)?.width == 550)
  }

  @Test func directionalMovesSwapWindows() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("move left")
    #expect(state.tree() == "h[v[3] v[2 1]]")
    try state.run("move right")
    #expect(state.tree() == "h[v[2] v[3 1]]")
  }

  @Test func nextAndPreviousFollowTheMasterOrder() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("focus next")
    #expect(state.focusedWindow == window(1))
    try state.run("focus next")
    #expect(state.focusedWindow == window(2))
    try state.run("focus prev")
    #expect(state.focusedWindow == window(1))
    try state.run("move next")
    #expect(state.tree() == "h[v[2] v[1 3]]")
    #expect(state.focusedWindow == window(1))
  }

  @Test func orientationTurnsTheMasterAreaUntilItsPositionChanges() throws {
    var state = CoreState.make(
      config: config(.masterStack) { $0.layout.masterStack.position = .right }, windows: [1, 2, 3])
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "v[h[2 3] h[1]]")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 270, width: 1000, height: 330))
    state.send(.configLoaded(config(.masterStack) { $0.layout.masterStack.position = .right }))
    #expect(state.tree() == "v[h[2 3] h[1]]")
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "h[v[2 3] v[1]]")
    try state.run("orientation vertical")
    state.send(.configLoaded(config(.masterStack) { $0.layout.masterStack.position = .left }))
    #expect(state.tree() == "h[v[1] v[2 3]]")
  }

  @Test func masterSizeAndCountChangeOneWorkspace() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("master-size +5%")
    #expect(state.frame(of: 1)?.width == 600)
    try state.run("master-size 30%")
    #expect(state.frame(of: 1)?.width == 300)
    try state.run("master-count +1")
    #expect(state.tree() == "h[v[1 2] v[3]]")
    try state.run("master-count +5")
    #expect(state.tree() == "h[v[1 2 3] v[]]")
    try state.run("master-count -1")
    #expect(state.tree() == "h[v[1 2] v[3]]")
    try state.run("master-count -9")
    #expect(state.tree() == "h[v[1] v[2 3]]")
    try state.run("master-count 2")
    try state.run("workspace 2")
    state.send(.windowCreated(info(4)))
    state.send(.windowCreated(info(5)))
    #expect(state.tree("2") == "h[v[4] v[5]]")
  }

  @Test func smartResizeOfALoneMasterChangesTheMasterShare() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    try state.run("resize smart +50")
    #expect(state.frame(of: 1)?.width == 600)
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    try state.run("resize smart +50")
    #expect(state.frame(of: 2)?.height == 350)
    #expect(state.frame(of: 1)?.width == 600)
  }

  @Test func editingAMasterSettingResetsWhatTheCommandsChanged() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("master-size 30%")
    try state.run("master-count 2")
    state.send(.configLoaded(config(.masterStack) { $0.innerGap = 0 }))
    #expect(state.frame(of: 1)?.width == 300)
    #expect(state.tree() == "h[v[1 2] v[3]]")
    state.send(.configLoaded(config(.masterStack) { $0.layout.masterStack.size = 0.4 }))
    #expect(state.frame(of: 1)?.width == 400)
    #expect(state.tree() == "h[v[1 2] v[3]]")
    state.send(
      .configLoaded(
        config(.masterStack) {
          $0.layout.masterStack.size = 0.4
          $0.layout.masterStack.count = 1
        }))
    #expect(state.tree() == "h[v[1 2] v[3]]")
    state.send(
      .configLoaded(
        config(.masterStack) {
          $0.layout.masterStack.size = 0.4
          $0.layout.masterStack.count = 3
        }))
    #expect(state.tree() == "h[v[1 2 3] v[]]")
  }

  @Test func aTileThatChangesAreaStartsAtAnEvenSize() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("resize height +100")
    #expect(state.frame(of: 2)?.height == 200)
    try state.run("master-count +1")
    #expect(state.frame(of: 1)?.height == 300)
    #expect(state.frame(of: 2)?.height == 300)
    #expect(state.frame(of: 3)?.height == 600)
  }

  @Test func aMasterLeavingTheLayoutForAWhileKeepsTheSizes() throws {
    var state = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try state.run("resize height +100")
    let frames = state.frames(of: "1")
    state.send(.windowMinimizedChanged(window(1), isMinimized: true))
    #expect(state.frame(of: 2)?.height == 600)
    state.send(.windowMinimizedChanged(window(1), isMinimized: false))
    #expect(state.frames(of: "1") == frames)
    #expect(state.frame(of: 3)?.height == 400)
  }

  @Test func resizingAStackOnTheLeftKeepsTheMasterSize() throws {
    var state = CoreState.make(
      config: config(.masterStack) { $0.layout.masterStack.position = .right }, windows: [1, 2, 3])
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    try state.run("resize height +100")
    #expect(state.frame(of: 1) == Rect(x: 450, y: 0, width: 550, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 450, height: 400))
    #expect(state.frame(of: 3) == Rect(x: 0, y: 400, width: 450, height: 200))
  }

  @Test func aRestartWithoutTheStackKeepsTheMasterSize() throws {
    var before = CoreState.make(config: config(.masterStack), windows: [1, 2])
    try before.run("master-size 70%")
    var after = CoreState.make(config: config(.masterStack))
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(.appSnapshot(pid, [info(1, frame: Rect(x: 999, y: 599, width: 300, height: 200))]))
    after.send(.windowCreated(info(3)))
    #expect(after.frame(of: 1)?.width == 700)
  }
}

struct LayoutSwitchTests {
  @Test func switchingRebuildsTheLayoutFromTheWindowOrder() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    try state.run("layout tree master-stack")
    #expect(state.workspaces["1"]?.layoutKind == .tree)
    #expect(state.tree() == "h[1 2 3]")
    try state.run("layout tree master-stack")
    #expect(state.tree() == "h[v[1] v[2 3]]")
    try state.run("layout dwindle")
    #expect(state.tree() == "h[1 v[2 3]]")
    #expect(state.focusedWindow == window(3))
  }

  @Test func theGivenWindowPicksTheWorkspaceToSwitch() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2])
    try state.run("move-to-workspace 3")
    state.send(.command(CommandRequest(commands: [.layout([.masterStack])], window: window(2))))
    #expect(state.workspaces["3"]?.layoutKind == .masterStack)
    #expect(state.workspaces["1"]?.layoutKind == .dwindle)
  }

  @Test func anEmptyWorkspaceSwitchesToo() throws {
    var state = CoreState.make(config: config(.dwindle))
    try state.run("layout master-stack")
    state.send(.windowCreated(info(1)))
    state.send(.windowCreated(info(2)))
    #expect(state.tree() == "h[v[1] v[2]]")
  }

  @Test func workspacesStartWithTheirConfiguredLayout() throws {
    var state = CoreState.make(
      config: config(.dwindle) {
        $0.workspaces = [WorkspaceSettings(name: "2", layout: .masterStack)]
      })
    try state.run("workspace 2")
    #expect(state.workspaces["2"]?.layoutKind == .masterStack)
    try state.run("workspace 3")
    #expect(state.workspaces["3"]?.layoutKind == .dwindle)
  }

  @Test func reloadingSwitchesOnlyWorkspacesWhoseConfiguredLayoutChanged() throws {
    var state = CoreState.make(config: config(.dwindle), windows: [1, 2])
    try state.run("move-to-workspace 2")
    try state.run("layout master-stack")
    state.send(.configLoaded(config(.tree)))
    #expect(state.workspaces["1"]?.layoutKind == .tree)
    #expect(state.workspaces["2"]?.layoutKind == .tree)
    try state.run("layout master-stack")
    state.send(.configLoaded(config(.tree) { $0.innerGap = 4 }))
    #expect(state.workspaces["1"]?.layoutKind == .masterStack)
  }

  private func restart(_ state: CoreState, with config: Config) throws -> CoreState {
    var after = CoreState.make(config: config)
    after.send(.sessionRestored(try #require(state.savedSession)))
    after.send(
      .appSnapshot(
        pid, [1, 2, 3].map { info($0, frame: Rect(x: 999, y: 599, width: 300, height: 200)) }))
    return after
  }

  @Test func restartsKeepEachWorkspaceLayout() throws {
    var before = CoreState.make(config: config(.dwindle), windows: [1, 2, 3])
    try before.run("layout master-stack")
    try before.run("promote")
    try before.run("orientation vertical")
    try before.run("master-count 2")
    let after = try restart(before, with: config(.dwindle))
    #expect(after.workspaces["1"]?.layoutKind == .masterStack)
    #expect(after.tree() == before.tree())
  }

  @Test func restartsFollowConfigChangesMadeWhileStopped() throws {
    let tree = CoreState.make(config: config(.tree), windows: [1, 2, 3])
    let switched = try restart(tree, with: config(.masterStack))
    #expect(switched.workspaces["1"]?.layoutKind == .masterStack)
    #expect(switched.tree() == "h[v[1] v[2 3]]")
    var masterStack = CoreState.make(config: config(.masterStack), windows: [1, 2, 3])
    try masterStack.run("master-count 2")
    let recounted = try restart(
      masterStack, with: config(.masterStack) { $0.layout.masterStack.count = 3 })
    #expect(recounted.tree() == "h[v[1 2 3] v[]]")
  }
}
