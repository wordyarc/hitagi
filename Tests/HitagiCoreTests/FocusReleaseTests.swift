import Testing

@testable import HitagiCore

struct FocusReleaseTests {
  func releases(_ effects: [Effect]) -> Bool {
    effects.contains { if case .releaseFocus = $0 { true } else { false } }
  }

  @Test func switchingToAnEmptyWorkspaceTakesTheFocusFromTheHiddenWindow() throws {
    var state = CoreState.make(windows: [1, 2])
    let stale = state.revision
    let effects = try state.run("workspace 5")
    #expect(effects.contains(.releaseFocus(state.revision)))
    state.send(.focusObserved(pid, window(2), afterRevision: stale))
    #expect(state.focusedWorkspace == "5")
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(state.focusedWorkspace == "1")
  }

  @Test func comingBackFromAnEmptyWorkspaceFocusesTheWindowAgain() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 5")
    let back = try state.run("workspace 1")
    #expect(back.contains(.app(pid, .focus(window(1), state.revision))))
  }

  @Test func movingTheLastWindowAwayReleasesTheFocus() throws {
    var state = CoreState.make(windows: [1])
    #expect(releases(try state.run("move-to-workspace 3")))
    #expect(state.focusedWorkspace == "1")
  }

  @Test func closingTheLastWindowStaysOnTheWorkspace() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    state.send(.windowCreated(info(2)))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    let stale = state.revision
    #expect(releases(state.send(.windowDestroyed(window(2)))))
    state.send(.focusObserved(pid, window(1), afterRevision: stale))
    #expect(state.focusedWorkspace == "2")
  }

  @Test func closingAWindowKeepsTheFocusOnItsWorkspace() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    for raw: UInt32 in [2, 3] {
      state.send(.windowCreated(info(raw)))
      state.send(.focusObserved(pid, window(raw), afterRevision: state.revision))
    }
    let stale = state.revision
    let effects = state.send(.windowDestroyed(window(3)))
    #expect(effects.contains(.app(pid, .focus(window(2), state.revision))))
    state.send(.focusObserved(pid, window(1), afterRevision: stale))
    #expect(state.focusedWorkspace == "2")
    #expect(state.focusedWindow == window(2))
  }

  @Test func windowsThatLeaveTheLayoutThemselvesKeepTheFocus() {
    var minimized = CoreState.make(windows: [1])
    #expect(!releases(minimized.send(.windowMinimizedChanged(window(1), isMinimized: true))))
    var fullscreen = CoreState.make(windows: [1])
    #expect(
      !releases(fullscreen.send(.windowNativeFullscreenChanged(window(1), isFullscreen: true))))
  }

  func stateWithNativeFullscreenWindowOnB() throws -> CoreState {
    var state = CoreState.make(windows: [1])
    try state.run("move-to-workspace B --focus-follows-window")
    state.send(.windowNativeFullscreenChanged(window(1), isFullscreen: true))
    try state.run("workspace T")
    state.send(.windowCreated(info(2)))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    return state
  }

  @Test func switchingToANativeFullscreenWindowFocusesIt() throws {
    var state = try stateWithNativeFullscreenWindowOnB()
    let effects = try state.run("workspace B")
    #expect(effects.contains(.app(pid, .focus(window(1), state.revision))))
    #expect(!releases(effects))
    #expect(state.focusedWindow == window(1))
  }

  @Test func activatingANativeFullscreenWindowKeepsItsFocus() throws {
    var state = try stateWithNativeFullscreenWindowOnB()
    let effects = state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    #expect(state.focusedWorkspace == "B")
    #expect(!effects.contains { if case .app(_, .focus) = $0 { true } else { false } })
    #expect(!releases(effects))
  }

  @Test func leavingANativeFullscreenWindowForAnEmptyWorkspaceReleasesTheFocus() throws {
    var state = try stateWithNativeFullscreenWindowOnB()
    try state.run("workspace B")
    #expect(releases(try state.run("workspace 5")))
  }

  @Test func anEmptyWorkspaceBesideAVisibleWindowKeepsTheFocus() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    #expect(!releases(try state.run("focus-monitor right")))
    #expect(state.focusedWorkspace == "2")
  }

  @Test func theFocusIsReleasedOnce() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 5")
    #expect(!releases(try state.run("workspace 6")))
    #expect(state.send(.windowTitleChanged(window(1), "x")).isEmpty)
  }

  @Test func coalesceKeepsOnlyTheLastFocusRequest() {
    let first = Revision(rawValue: 1)
    let second = Revision(rawValue: 2)
    #expect(
      coalesce([.app(pid, .focus(window(1), first)), .releaseFocus(second)])
        == [.releaseFocus(second)])
    #expect(
      coalesce([.releaseFocus(first), .app(pid, .focus(window(1), second))])
        == [.app(pid, .focus(window(1), second))])
  }
}
