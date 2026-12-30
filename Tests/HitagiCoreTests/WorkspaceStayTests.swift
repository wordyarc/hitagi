import Testing

@testable import HitagiCore

struct WorkspaceStayTests {
  @Test func hidingTheLastAppIgnoresTheActivationItCauses() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let activation = state.revision
    let effects = state.send(.appHiddenChanged(pid, isHidden: true))
    #expect(effects.contains(.releaseFocus(state.revision)))
    state.send(.focusObserved(otherPID, window(2), afterRevision: activation))
    #expect(state.focusedWorkspace == "1")
  }

  @Test func activationAfterTheHideSettlesStillSwitches() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    state.send(.appHiddenChanged(pid, isHidden: true))
    state.send(.focusObserved(otherPID, window(2), afterRevision: state.revision))
    #expect(state.focusedWorkspace == "2")
  }

  @Test func quittingTheLastAppIgnoresTheActivationItCauses() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let activation = state.revision
    state.send(.appTerminated(pid))
    state.send(.focusObserved(otherPID, window(2), afterRevision: activation))
    #expect(state.focusedWorkspace == "1")
  }

  func stateWithMinimizedWindowOnWorkspace2() throws -> CoreState {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    state.send(.windowCreated(info(2)))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    state.send(.windowMinimizedChanged(window(2), isMinimized: true))
    try state.run("workspace 1")
    return state
  }

  @Test func aWindowRestoredFromTheDockJoinsTheCurrentWorkspace() throws {
    var state = try stateWithMinimizedWindowOnWorkspace2()
    state.send(.windowMinimizedChanged(window(2), isMinimized: false))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(state.windows[window(2)]?.workspace == "1")
    #expect(state.focusedWorkspace == "1")
    #expect(state.focusedWindow == window(2))
    #expect(state.tree("1") == "h[1 2]")
  }

  @Test func focusOnAMinimizedWindowRestoresItBeforeTheEventArrives() throws {
    var state = try stateWithMinimizedWindowOnWorkspace2()
    let effects = state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(state.windows[window(2)]?.isMinimized == false)
    #expect(state.windows[window(2)]?.workspace == "1")
    #expect(state.focusedWindow == window(2))
    #expect(!effects.contains { if case .app(_, .focus) = $0 { true } else { false } })
    state.send(.windowMinimizedChanged(window(2), isMinimized: false))
    #expect(state.tree("1") == "h[1 2]")
  }

  @Test func aRestoredWindowOnAVisibleWorkspaceStaysThere() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(2, frame: Rect(x: 1100, y: 10, width: 300, height: 200))))
    state.send(.windowMinimizedChanged(window(2), isMinimized: true))
    try state.run("focus-monitor left")
    state.send(.windowMinimizedChanged(window(2), isMinimized: false))
    #expect(state.windows[window(2)]?.workspace == "2")
  }

  @Test func clickingAnEmptyMonitorFocusesItsWorkspace() {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    let effects = state.send(
      .mouseButtonChanged(isPressed: true, location: Point(x: 1400, y: 300)))
    #expect(state.focusedWorkspace == "2")
    #expect(!effects.contains { if case .app(_, .focus) = $0 { true } else { false } })
    #expect(!effects.contains { if case .releaseFocus = $0 { true } else { false } })
    state.send(.windowCreated(info(3)))
    #expect(state.windows[window(3)]?.workspace == "2")
  }

  @Test func clicksOnOccupiedOrFocusedMonitorsLeaveTheFocusAlone() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(2, frame: Rect(x: 1100, y: 10, width: 300, height: 200))))
    try state.run("focus-monitor left")
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 1400, y: 300)))
    #expect(state.focusedWorkspace == "1")
    state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 500, y: 300)))
    #expect(state.focusedWorkspace == "1")
  }
}
