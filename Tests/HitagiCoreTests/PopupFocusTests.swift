import Testing

@testable import HitagiCore

struct PopupFocusTests {
  let popup = window(99)

  func observe(
    _ id: WindowID?, main: WindowID? = nil, of app: ProcessID = otherPID,
    in state: inout CoreState
  ) -> [Effect] {
    state.send(.focusObserved(app, id, main: main, afterRevision: state.revision))
  }

  func focusRequests(_ effects: [Effect]) -> [WindowID] {
    effects.compactMap { if case .app(_, .focus(let id, _)) = $0 { id } else { nil } }
  }

  @Test func closingAPopupKeepsTheWorkspaceAndItsFocus() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    #expect(observe(popup, main: window(2), in: &state).isEmpty)
    let stale = state.revision
    let effects = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "1")
    #expect(focusRequests(effects) == [window(1)])
    state.send(.focusObserved(otherPID, window(2), main: window(2), afterRevision: stale))
    #expect(state.focusedWorkspace == "1")
  }

  @Test func closingAPopupThatWasMainItselfKeepsTheWorkspace() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: popup, in: &state)
    _ = observe(popup, main: popup, in: &state)
    #expect(focusRequests(observe(window(2), main: window(2), in: &state)) == [window(1)])
    #expect(state.focusedWorkspace == "1")
  }

  @Test func focusMayPassThroughNoWindowAtAll() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: window(2), in: &state)
    _ = observe(nil, in: &state)
    _ = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "1")
  }

  @Test func closingAPopupOnAnEmptyWorkspaceReleasesTheFocus() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    try state.run("workspace 5")
    _ = observe(popup, main: window(2), in: &state)
    let effects = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "5")
    #expect(effects.contains(.releaseFocus(state.revision)))
  }

  @Test func pickingAnotherWindowInAPopupFollowsIt() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    state.open(2)
    try state.run("workspace 1")
    _ = observe(popup, main: window(1), of: pid, in: &state)
    _ = observe(window(2), main: window(2), of: pid, in: &state)
    #expect(state.focusedWorkspace == "2")
    #expect(state.focusedWindow == window(2))
  }

  @Test func activatingTheAppAfterAnotherOneFollowsIt() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: window(2), in: &state)
    _ = observe(window(1), main: window(1), of: pid, in: &state)
    _ = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "2")
  }

  @Test func activatingTheAppAfterOneWithoutWindowsFollowsIt() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: window(2), in: &state)
    _ = observe(nil, of: pid, in: &state)
    _ = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "2")
  }

  @Test func activatingTheAppAfterAWorkspaceSwitchFollowsIt() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: window(2), in: &state)
    try state.run("workspace 5")
    _ = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "2")
  }

  @Test func closingAPopupOverItsVisibleWindowRequestsNothing() {
    var state = CoreState.make(windows: [1, 2])
    _ = observe(popup, main: window(2), of: pid, in: &state)
    #expect(observe(window(2), main: window(2), of: pid, in: &state).isEmpty)
    #expect(state.focusedWindow == window(2))
  }

  @Test func closingAPopupOfAnotherVisibleWindowFocusesThatWindow() {
    var state = CoreState.make(windows: [2, 1])
    _ = observe(popup, main: window(2), of: pid, in: &state)
    #expect(state.focusedWindow == window(1))
    #expect(observe(window(2), main: window(2), of: pid, in: &state).isEmpty)
    #expect(state.focusedWindow == window(2))
  }

  @Test func aPausedManagerFollowsTheFocus() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    try state.run("enable off")
    _ = observe(popup, main: window(2), in: &state)
    _ = observe(window(2), main: window(2), in: &state)
    #expect(state.focusedWorkspace == "2")
  }

  @Test func aNativeTabReplacingTheOpenerInheritsIt() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    _ = observe(popup, main: window(2), in: &state)
    let tab = WindowInfo(
      id: window(3), pid: otherPID, title: "Tab", frame: Rect(x: 10, y: 10, width: 300, height: 200)
    )
    state.send(.windowReplaced(window(2), by: tab))
    _ = observe(window(3), main: window(3), in: &state)
    #expect(state.focusedWorkspace == "1")
  }
}
