import Testing

@testable import HitagiCore

struct FocusReclaimTests {
  static let popup = window(99)

  func stateWithFocusElsewhere(
    on id: WindowID? = popup, windows: [UInt32] = [1, 2]
  ) -> CoreState {
    var state = CoreState.make(windows: windows)
    state.send(.focusObserved(otherPID, id, afterRevision: state.revision))
    return state
  }

  func focusRequests(_ effects: [Effect]) -> [WindowID] {
    effects.compactMap { if case .app(_, .focus(let id, _)) = $0 { id } else { nil } }
  }

  @Test(arguments: [popup, nil])
  func theHotkeyOfTheCurrentWorkspaceTakesTheFocusBack(from id: WindowID?) throws {
    var state = stateWithFocusElsewhere(on: id)
    let effects = try state.run("workspace 1")
    #expect(effects == [.app(pid, .focus(window(2), state.revision))])
  }

  @Test(arguments: [
    "workspace 1", "focus right", "focus tiling", "focus-monitor main",
    "workspace next --wrap-around",
  ])
  func navigationThatStaysInPlaceTakesTheFocusBack(_ command: String) throws {
    var state = stateWithFocusElsewhere()
    #expect(focusRequests(try state.run(command)) == [window(2)])
  }

  @Test func theFocusIsTakenBackOnce() throws {
    var state = stateWithFocusElsewhere()
    #expect(focusRequests(try state.run("workspace 1")) == [window(2)])
    #expect(state.send(.windowTitleChanged(window(2), "x")).isEmpty)
    #expect(state.send(.focusObserved(pid, window(2), afterRevision: state.revision)).isEmpty)
  }

  @Test func focusSeenBeforeTheCommandDoesNotUndoIt() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let stale = state.revision
    state.send(.focusObserved(otherPID, nil, afterRevision: stale))
    try state.run("workspace 1")
    state.send(.focusObserved(otherPID, window(2), afterRevision: stale))
    #expect(state.focusedWorkspace == "1")
  }

  @Test(arguments: [
    "resize width +50", "move right", "balance-sizes", "fullscreen", "layout dwindle",
    "exec true", "mode service", "reload-config", "close",
  ])
  func otherCommandsLeaveTheFocusWhereItIs(_ command: String) throws {
    var state = stateWithFocusElsewhere()
    #expect(focusRequests(try state.run(command)).isEmpty)
  }

  @Test func aFailedCommandLeavesTheFocusWhereItIs() throws {
    var state = stateWithFocusElsewhere()
    #expect(try state.result(of: "focus-monitor 7") == .failure(.noMonitor))
    #expect(state.send(.windowTitleChanged(window(2), "x")).isEmpty)
  }

  @Test func eventsLeaveTheFocusWhereItIs() {
    var state = stateWithFocusElsewhere()
    #expect(focusRequests(state.send(.configLoaded(gaplessConfig))).isEmpty)
    #expect(
      focusRequests(state.send(.monitorsChanged([mainMonitor, rightMonitor]))).isEmpty)
    #expect(
      focusRequests(state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 5, y: 5))))
        .isEmpty)
  }

  @Test func anEmptyCurrentWorkspaceHasNothingToFocus() throws {
    var state = stateWithFocusElsewhere(windows: [])
    #expect(try state.run("workspace 1").isEmpty)
  }

  @Test func aPausedManagerTakesNothing() throws {
    var state = stateWithFocusElsewhere()
    try state.run("enable off")
    #expect(focusRequests(try state.run("workspace 1")).isEmpty)
  }
}
