import Testing

@testable import HitagiConfig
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

  @Test func appTerminationRemovesItsWindows() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.appTerminated(pid))
    #expect(state.windows.isEmpty)
    #expect(state.tree() == "h[]")
  }
}

struct DiffTests {
  @Test func repeatedReduceIsStable() {
    var state = CoreState.make(windows: [1, 2])
    let effects = state.send(.windowTitleChanged(window(1), "Renamed"))
    #expect(effects.isEmpty)
  }

  @Test func staleObservationsAreIgnored() {
    var state = CoreState.make(windows: [1])
    let before = state.revision
    state.send(.windowCreated(info(2)))
    state.send(
      .windowFrameObserved(
        window(1), Rect(x: 0, y: 0, width: 1000, height: 600), afterRevision: before))
    #expect(state.windows[window(1)]?.frame == Rect(x: 0, y: 0, width: 500, height: 600))
  }

  @Test func appConstraintIsAcceptedWithoutRetry() {
    var state = CoreState.make(windows: [1, 2])
    let constrained = Rect(x: 0, y: 0, width: 480, height: 600)
    let effects = state.send(
      .windowFrameObserved(window(1), constrained, afterRevision: state.revision))
    #expect(effects.isEmpty)
    #expect(state.windows[window(1)]?.frame == constrained)
  }

  @Test func floatingWindowsAdoptUserMoves() {
    var state = CoreState.make(windows: [1])
    state.send(.windowCreated(info(2, subrole: "AXDialog")))
    let moved = Rect(x: 400, y: 300, width: 300, height: 200)
    let effects = state.send(.windowFrameObserved(window(2), moved, afterRevision: state.revision))
    #expect(effects.isEmpty)
    #expect(state.windows[window(2)]?.floatingFrame == moved)
  }

  @Test func staleFocusObservationDoesNotOverrideRequestedFocus() throws {
    var state = CoreState.make(windows: [1, 2])
    let before = state.revision
    try state.run("focus left")
    #expect(state.focusedWindow == window(1))
    state.send(.focusObserved(pid, window(2), afterRevision: before))
    #expect(state.focusedWindow == window(1))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(state.focusedWindow == window(2))
  }

  @Test func coalesceKeepsTheLastGlobalEffectsAndLeavesTheRestInOrder() {
    let other = ProcessID(rawValue: pid.rawValue + 1)
    let r = Revision.initial
    let small = Rect(x: 0, y: 0, width: 1, height: 1)
    let large = Rect(x: 0, y: 0, width: 2, height: 2)
    let error = ConfigError(file: "hitagi.toml", message: "Unknown key 'x'")
    let effects = coalesce([
      .app(pid, .place(window(1), .frame(small), r)),
      .app(pid, .focus(window(2), r)),
      .app(pid, .snapshot),
      .configReloaded(errors: [error]),
      .reloadConfig,
      .app(other, .snapshot),
      .app(pid, .place(window(1), .frame(large), r)),
      .app(other, .focus(window(3), r)),
      .app(pid, .snapshot),
      .configReloaded(errors: []),
      .reloadConfig,
      .app(pid, .close(window(2))),
    ])
    #expect(
      effects == [
        .app(pid, .place(window(1), .frame(small), r)),
        .app(other, .snapshot),
        .app(pid, .place(window(1), .frame(large), r)),
        .app(other, .focus(window(3), r)),
        .app(pid, .snapshot),
        .configReloaded(errors: []),
        .reloadConfig,
        .app(pid, .close(window(2))),
      ]
    )
  }

  @Test func mouseDragSwapsTiledWindows() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 100, y: 10)))
    state.send(
      .windowFrameObserved(
        window(1), Rect(x: 600, y: 0, width: 500, height: 600), afterRevision: state.revision))
    let effects = state.send(.mouseButtonChanged(isPressed: false, location: Point(x: 700, y: 10)))
    #expect(state.tree() == "h[2 1]")
    #expect(
      placements(in: effects)[window(1)] == .frame(Rect(x: 500, y: 0, width: 500, height: 600)))
  }

  @Test func suspendedCoreEmitsNoWindowEffects() throws {
    var state = CoreState.make(windows: [1])
    state.send(.accessibilityChanged(isGranted: false))
    let effects = state.send(.windowCreated(info(2)))
    #expect(placements(in: effects).isEmpty)
    let result = state.send(
      .command(CommandRequest(id: RequestID(rawValue: 7), commands: [.focus(.left)])))
    #expect(
      result.contains(
        .reply(RequestID(rawValue: 7), .failure(.accessibilityNotGranted))))
  }

  @Test func terminationRevealsHiddenWindows() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    let effects = state.send(.terminationRequested)
    #expect(
      placements(in: effects)[window(1)] == .frame(Rect(x: 0, y: 0, width: 1000, height: 600)))
  }
}

struct PresentationTests {
  @Test func changesNameWhatSubscribersSee() throws {
    let config = gaplessConfig.with { $0.modes.append(BindingMode(name: "resize", bindings: [])) }
    var state = CoreState.make(config: config, windows: [1, 2])
    let main = state.presentation
    try state.run("mode resize")
    #expect(state.presentation.changes(since: main) == [.modeChanged("resize")])
    let resizing = state.presentation
    try state.run("mode main; mode resize")
    #expect(state.presentation == resizing)
    try state.run("focus left")
    #expect(state.presentation.changes(since: resizing) == [.windowFocused(window(1))])
  }

  @Test func overlaysDisappearWhileWindowsAreNotManaged() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("container-layout tabbed")
    #expect(state.presentation.tabBars.count == 1)
    state.send(.sessionChanged(isActive: false))
    #expect(state.presentation.tabBars.isEmpty)
    #expect(state.presentation.status.workspace == state.focusedWorkspace)
    state.send(.sessionChanged(isActive: true))
    #expect(state.presentation.tabBars.count == 1)
  }
}
