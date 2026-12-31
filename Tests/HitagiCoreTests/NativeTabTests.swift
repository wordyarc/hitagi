import Testing

@testable import HitagiCore

struct NativeTabTests {
  private func tab(_ raw: UInt32, replacing old: UInt32, in state: CoreState) -> WindowInfo {
    info(raw, frame: state.windows[window(old)]?.frame ?? Rect(x: 0, y: 0, width: 1, height: 1))
  }

  @Test(arguments: LayoutKind.allCases)
  func selectedTabTakesThePreviousTabsSlot(_ layout: LayoutKind) {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.layout.defaultKind = layout }, windows: [1, 2, 3])
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    let frames = [1, 2, 3].map { state.frame(of: $0) }
    let effects = state.send(.windowReplaced(window(2), by: tab(4, replacing: 2, in: state)))
    #expect(state.windows[window(2)] == nil)
    #expect([1, 4, 3].map { state.frame(of: $0) } == frames)
    #expect(state.focusedWindow == window(4))
    #expect(effects.isEmpty)
  }

  @Test func focusObservedOnTheNewTabRequestsNothing() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.windowReplaced(window(2), by: tab(3, replacing: 2, in: state)))
    let effects = state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    #expect(effects.isEmpty)
  }

  @Test func tabsOfAWindowOnAHiddenWorkspaceStayHiddenUntilItIsShown() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    #expect(state.send(.windowReplaced(window(1), by: tab(5, replacing: 1, in: state))).isEmpty)
    #expect(state.windows[window(5)]?.workspace == "1")
    #expect(state.focusedWorkspace == "2")
    let effects = try state.run("workspace 1")
    #expect(
      placements(in: effects) == [window(5): .frame(Rect(x: 0, y: 0, width: 1000, height: 600))])
  }

  @Test func aTabSelectedWhileThePreviousOneIsBeingHiddenIsHiddenToo() throws {
    var state = CoreState.make(windows: [1])
    let selected = tab(5, replacing: 1, in: state)
    let hidden = try #require(placements(in: try state.run("workspace 2"))[window(1)])
    let effects = state.send(.windowReplaced(window(1), by: selected))
    #expect(state.windows[window(5)]?.workspace == "1")
    #expect(state.focusedWorkspace == "2")
    #expect(placements(in: effects) == [window(5): hidden])
  }

  @Test func aTabSelectedDuringADragIsNotPulledBack() {
    var state = CoreState.make(windows: [1, 2])
    let dragged = Rect(x: 200, y: 100, width: 500, height: 600)
    state.send(.mouseButtonChanged(isPressed: true, location: dragged.center))
    let effects = state.send(.windowReplaced(window(1), by: info(3, frame: dragged)))
    #expect(placements(in: effects).isEmpty)
  }

  @Test func floatingTabsKeepTheFloatingFrame() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("float toggle")
    let floating = try #require(state.windows[window(2)]?.floatingFrame)
    let effects = state.send(.windowReplaced(window(2), by: tab(3, replacing: 2, in: state)))
    #expect(state.windows[window(3)]?.kind == .floating)
    #expect(state.windows[window(3)]?.floatingFrame == floating)
    #expect(state.workspaces["1"]?.floating == [window(3)])
    #expect(effects.isEmpty)
  }

  @Test func aFloatingTabSelectedWhileHiddenComesBackToTheFloatingFrame() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("float toggle")
    let floating = try #require(state.windows[window(2)]?.floatingFrame)
    try state.run("workspace 2")
    let parked = Rect(x: 999, y: 599, width: floating.width, height: floating.height)
    state.send(.windowReplaced(window(2), by: info(3, frame: parked)))
    let effects = try state.run("workspace 1")
    #expect(placements(in: effects)[window(3)] == .frame(floating))
  }

  @Test func aTabSelectedDuringAResizeKeepsTheResize() {
    var state = CoreState.make(windows: [1, 2])
    let resized = Rect(x: 0, y: 0, width: 600, height: 600)
    state.send(.mouseButtonChanged(isPressed: true, location: resized.center))
    state.send(.windowFrameObserved(window(1), resized, afterRevision: state.revision))
    state.send(.windowReplaced(window(1), by: info(3, frame: resized)))
    state.send(.mouseButtonChanged(isPressed: false, location: resized.center))
    #expect(state.frame(of: 3) == resized)
    #expect(state.frame(of: 2) == Rect(x: 600, y: 0, width: 400, height: 600))
  }

  @Test func aTabSelectedAlongWithAMoveToAnEmptyMonitorKeepsTheFocus() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    let selected = tab(3, replacing: 1, in: state)
    let effects = reduce(
      &state,
      [
        .windowReplaced(window(1), by: selected),
        .command(CommandRequest(commands: try Command.parse("focus-monitor right"))),
      ])
    #expect(state.focusedWorkspace == "2")
    #expect(!effects.contains { if case .releaseFocus = $0 { true } else { false } })
  }

  @Test func aTabSavedBeforeTheRestartTakesTheSlotOfTheSelectedTab() throws {
    let before = CoreState.make(windows: [1, 2])
    var after = CoreState.make()
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(.windowCreated(info(1)))
    after.send(.windowCreated(info(3)))
    after.send(.windowReplaced(window(3), by: info(2)))
    #expect(after.tree() == "h[1 2]")
    #expect(after.restoration == nil)
  }

  @Test func fullscreenFollowsTheSelectedTab() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("fullscreen")
    state.send(.windowReplaced(window(2), by: tab(3, replacing: 2, in: state)))
    #expect(state.workspaces["1"]?.fullscreenWindow == window(3))
    #expect(state.frame(of: 3) == Rect(x: 0, y: 0, width: 1000, height: 600))
  }

  @Test func unknownPreviousTabAdoptsTheWindow() {
    var state = CoreState.make(windows: [1])
    state.send(.windowReplaced(window(9), by: info(2)))
    #expect(state.tree() == "h[1 2]")
  }

  @Test func knownSelectedTabDropsThePreviousOne() {
    var state = CoreState.make(windows: [1, 2, 3])
    state.send(.windowReplaced(window(1), by: info(3)))
    #expect(state.windows.keys.sorted() == [window(2), window(3)])
    #expect(state.tree() == "h[2 3]")
  }

  @Test func tabsOfAnotherAppDoNotReplaceTheWindow() {
    var state = CoreState.make(windows: [1])
    state.send(.appLaunched(App(pid: otherPID, bundleID: "com.example.other", name: "Other")))
    state.send(
      .windowReplaced(
        window(1),
        by: WindowInfo(
          id: window(2), pid: otherPID, frame: Rect(x: 10, y: 10, width: 300, height: 200))))
    #expect(state.tree() == "h[1 2]")
  }
}
