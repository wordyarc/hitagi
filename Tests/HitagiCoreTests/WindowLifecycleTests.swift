import Testing

@testable import HitagiCore

struct WindowLifecycleTests {
  @Test func newWindowsAreTiledAfterTheFocusedOne() throws {
    var state = CoreState.make(windows: [1, 2])
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    let effects = state.send(.windowCreated(info(3)))
    #expect(state.tree() == "h[1 3 2]")
    #expect(
      placements(in: effects)[window(3)] == .frame(Rect(x: 333, y: 0, width: 334, height: 600)))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 333, height: 600))
  }

  @Test func dialogsFloatAndKeepTheirFrame() {
    var state = CoreState.make(windows: [1])
    let dialog = info(2, frame: Rect(x: 100, y: 100, width: 200, height: 100), subrole: "AXDialog")
    let effects = state.send(.windowCreated(dialog))
    #expect(state.windows[window(2)]?.kind == .floating)
    #expect(state.tree() == "h[1]")
    #expect(placements(in: effects)[window(2)] == nil)
  }

  @Test func popupsAreNotManaged() {
    var state = CoreState.make()
    var popup = info(1)
    popup.level = 3
    state.send(.windowCreated(popup))
    #expect(state.windows.isEmpty)
  }

  @Test func rulesOverrideClassification() throws {
    let pattern = try TitlePattern("^Window 2$")
    let config = gaplessConfig.with {
      $0.windowRules = [
        WindowRule(
          bundleID: "com.example.app", titlePattern: pattern,
          actions: [.float, .moveToWorkspace("chat")])
      ]
    }
    var state = CoreState.make(config: config, windows: [1])
    state.send(.windowCreated(info(2)))
    #expect(state.windows[window(2)]?.kind == .floating)
    #expect(state.windows[window(2)]?.workspace == "chat")
  }

  @Test func destroyedWindowClosesTheGapAndFocusMovesToRecentWindow() {
    var state = CoreState.make(windows: [1, 2, 3])
    let effects = state.send(.windowDestroyed(window(3)))
    #expect(state.tree() == "h[1 2]")
    #expect(effects.contains(.app(pid, .focus(window(2), state.revision))))
    #expect(placements(in: effects)[window(1)] == .frame(Rect(x: 0, y: 0, width: 500, height: 600)))
  }

  @Test func minimizedWindowKeepsItsPlace() {
    var state = CoreState.make(windows: [1, 2, 3])
    state.send(.windowMinimizedChanged(window(2), isMinimized: true))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 2) == nil)
    let effects = state.send(.windowMinimizedChanged(window(2), isMinimized: false))
    #expect(state.tree() == "h[1 2 3]")
    #expect(
      placements(in: effects)[window(2)] == .frame(Rect(x: 333, y: 0, width: 334, height: 600)))
  }

  @Test func snapshotRemovesMissingWindowsOnlyWhileActive() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.sessionChanged(isActive: false))
    state.send(.appSnapshot(pid, [info(1)]))
    state.send(.windowDestroyed(window(1)))
    #expect(state.windows.count == 2)
    let effects = state.send(.sessionChanged(isActive: true))
    #expect(effects.contains(.app(pid, .snapshot)))
    state.send(.appSnapshot(pid, [info(1)]))
    #expect(state.windows.keys.sorted() == [window(1)])
  }

  @Test func unreadableWindowsKeepTheirWorkspaces() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("workspace 2")
    state.open(3)
    state.send(.appSnapshot(pid, [info(3)], unreadable: [window(1)]))
    #expect(state.windows.keys.sorted() == [window(1), window(3)])
    state.send(.appSnapshot(pid, [info(1), info(3)]))
    #expect(state.windows[window(1)]?.workspace == "1")
    #expect(state.windows[window(3)]?.workspace == "2")
  }

  @Test(arguments: [
    (
      Event.windowNativeFullscreenChanged(window(2), isFullscreen: true),
      Event.windowNativeFullscreenChanged(window(2), isFullscreen: false)
    ),
    (
      .appSnapshot(
        pid,
        [
          info(1),
          WindowInfo(id: window(2), pid: pid, frame: info(2).frame, isNativeFullscreen: true),
        ]),
      .appSnapshot(pid, [info(1), info(2)])
    ),
  ])
  func windowsLeavingNativeFullscreenAreLaidOutAgain(_ entering: Event, _ leaving: Event) {
    var state = CoreState.make(windows: [1, 2])
    state.send(entering)
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 1000, height: 600))
    let effects = state.send(leaving)
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(2): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
      ])
  }

  @Test func windowsOfAnUnhiddenAppAreLaidOutAgain() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.appHiddenChanged(pid, isHidden: true))
    let effects = state.send(.appHiddenChanged(pid, isHidden: false))
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(2): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
      ])
  }

  @Test(arguments: [
    (Event.sessionChanged(isActive: false), Event.sessionChanged(isActive: true)),
    (.accessibilityChanged(isGranted: false), .accessibilityChanged(isGranted: true)),
  ])
  func resumingPlacesAndFocusesEveryWindowAgain(_ pause: Event, _ resume: Event) {
    var state = CoreState.make(windows: [1, 2])
    state.send(pause)
    let effects = state.send(resume)
    #expect(effects.contains(.app(pid, .snapshot)))
    #expect(effects.contains(.app(pid, .focus(window(2), state.revision))))
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(2): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
      ])
  }

  @Test func appTerminationRemovesItsWindows() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.appTerminated(pid))
    #expect(state.windows.isEmpty)
    #expect(state.tree() == "h[]")
  }
}
