import Testing

@testable import HitagiCore

struct PauseTests {
  @Test func pausingRevealsHiddenWindowsAndStopsManagingThem() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    state.send(.windowCreated(info(2)))
    let running = state.presentation
    let paused = try state.run("enable off")
    #expect(!state.readiness.isEnabled)
    #expect(
      placements(in: paused) == [window(1): .frame(Rect(x: 0, y: 0, width: 1000, height: 600))])
    #expect(paused.contains(.registerHotkeys([])))
    #expect(state.presentation.changes(since: running) == [.enabledChanged(false)])

    #expect(placements(in: state.send(.windowCreated(info(3)))).isEmpty)
    let refused = state.send(
      .command(CommandRequest(id: RequestID(rawValue: 1), commands: [.focus(.left)])))
    #expect(
      refused.contains(.reply(RequestID(rawValue: 1), .failure(.paused))))
  }

  @Test func resumingLaysOutEveryWindowAgain() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    state.send(.windowCreated(info(2)))
    try state.run("enable toggle")
    state.send(.windowCreated(info(3)))
    let paused = state.presentation
    let resumed = try state.run("enable toggle")
    #expect(state.readiness.isEnabled)
    #expect(resumed.contains(.app(pid, .snapshot)))
    #expect(state.presentation.changes(since: paused).contains(.enabledChanged(true)))
    #expect(resumed.contains(.registerHotkeys(gaplessConfig.bindings(in: "main").map(\.hotkey))))
    #expect(
      placements(in: resumed) == [
        window(1): .hidden(Point(x: 999, y: 599)),
        window(2): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(3): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
      ])
  }

  @Test func repeatingTheCurrentStateChangesNothing() throws {
    var state = CoreState.make(windows: [1])
    #expect(try state.run("enable on").isEmpty)
    try state.run("enable off")
    #expect(try state.run("enable off").isEmpty)
  }

  @Test func onlyBindingsThatRunEnableStayActiveWhilePaused() {
    let focusLeft = Hotkey(.option, .h)
    let pause = Hotkey(.option, .p)
    let config = gaplessConfig.with {
      $0.modes = [
        BindingMode(
          name: ModeName.main,
          bindings: [Keybinding(focusLeft, [.focus(.left)]), Keybinding(pause, [.enable(.toggle)])])
      ]
    }
    var state = CoreState.make(config: config, windows: [1, 2])
    let paused = state.send(.hotkeyPressed(pause))
    #expect(paused.contains(.registerHotkeys([pause])))
    #expect(state.send(.hotkeyPressed(focusLeft)).isEmpty)
    let resumed = state.send(.hotkeyPressed(pause))
    #expect(state.readiness.isEnabled)
    #expect(resumed.contains(.registerHotkeys([focusLeft, pause])))
  }

  @Test func quittingWhilePausedMovesNothingTwice() throws {
    var state = CoreState.make(windows: [1])
    try state.run("workspace 2")
    try state.run("enable off")
    #expect(placements(in: state.send(.terminationRequested)).isEmpty)
  }

  @Test func statusSummarisesWhatTheMenuBarShows() throws {
    var state = CoreState.make(windows: [1])
    let groups = [
      WorkspaceGroup(
        monitorName: nil,
        workspaces: [
          WorkspaceIndicator(name: "1", isVisible: true, isFocused: true, emphasis: .plain)
        ])
    ]
    let workspaces = [
      MonitorStatus(
        name: "Built-in",
        workspaces: [
          WorkspaceStatus(name: "1", apps: ["Example"], isVisible: true, isFocused: true)
        ])
    ]
    #expect(
      state.status
        == Status(
          workspace: "1", mode: .main, isEnabled: true,
          isAccessibilityGranted: true, isSecureInputEnabled: false, configErrors: [],
          menuBarStyle: .names, groups: groups))
    #expect(state.monitorStatuses == workspaces)
    state.send(.accessibilityChanged(isGranted: false))
    state.send(.secureInputChanged(isEnabled: true))
    try state.run("enable off")
    try state.run("mode service")
    let error = ConfigError(file: "hitagi.toml", message: "Oops")
    state.send(.configFailed(error))
    #expect(
      state.status
        == Status(
          workspace: "1", mode: "service", isEnabled: false,
          isAccessibilityGranted: false, isSecureInputEnabled: true,
          configErrors: [error], menuBarStyle: .names, groups: groups))
    #expect(state.monitorStatuses == workspaces)
  }
}
