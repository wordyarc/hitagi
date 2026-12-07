import Testing

@testable import HitagiCore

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

  @Test func appConstraintIsAcceptedWithoutRetry() throws {
    var state = CoreState.make(windows: [1])
    let placed = try #require(placementRevision(of: 1, in: state.open(2)))
    let constrained = Rect(x: 0, y: 0, width: 480, height: 600)
    let effects = state.send(.windowFrameObserved(window(1), constrained, afterRevision: placed))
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

  @Test(arguments: [
    ([Event.accessibilityChanged(isGranted: false)], CommandError.accessibilityNotGranted),
    ([.sessionChanged(isActive: false)], .suspended),
    ([.command(CommandRequest(commands: [.enable(.off)]))], .paused),
    (
      [
        .accessibilityChanged(isGranted: false),
        .command(CommandRequest(commands: [.enable(.off)])),
      ],
      .paused
    ),
  ])
  func unmanagedWindowsStayPutAndCommandsSayWhy(_ events: [Event], _ reason: CommandError) {
    var state = CoreState.make(windows: [1])
    for event in events {
      state.send(event)
    }
    #expect(placements(in: state.send(.windowCreated(info(2)))).isEmpty)
    let id = RequestID(rawValue: 7)
    let effects = state.send(.command(CommandRequest(id: id, commands: [.focus(.left)])))
    #expect(effects == [.reply(id, .failure(reason))])
  }

  @Test func terminationRevealsHiddenWindows() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    let effects = state.send(.terminationRequested)
    #expect(
      placements(in: effects)[window(1)] == .frame(Rect(x: 0, y: 0, width: 1000, height: 600)))
  }
}
