import Testing

@testable import HitagiCore

struct ConfigReloadTests {
  private let request = RequestID(rawValue: 7)

  @Test func reloadRepliesOnceTheConfigIsLoaded() {
    var state = CoreState.make()
    let requested = state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    #expect(requested.contains(.reloadConfig))
    #expect(!requested.contains { if case .reply = $0 { true } else { false } })
    let loaded = state.send(.configLoaded(gaplessConfig))
    #expect(loaded.contains(.reply(request, .success)))
    #expect(loaded.contains(.configReloaded(errors: [])))
  }

  @Test func failedReloadKeepsTheConfigAndReportsTheError() {
    var state = CoreState.make()
    state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    let error = ConfigError(
      file: "hitagi.toml", position: ConfigError.Position(line: 1, column: 1),
      message: "Expected a value")
    let failed = state.send(.configFailed(error))
    #expect(failed.contains(.reply(request, .failure(.configErrors([error])))))
    #expect(failed.contains(.configReloaded(errors: [error])))
    #expect(state.config == gaplessConfig)
    #expect(state.configErrors == [error])
    state.send(.configLoaded(gaplessConfig))
    #expect(state.configErrors.isEmpty)
  }

  @Test func skippedSettingsApplyTheRestAndReportEachError() {
    var state = CoreState.make()
    state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    let config = gaplessConfig.with { $0.innerGap = 3 }
    let errors = [
      ConfigError(file: "a", position: ConfigError.Position(line: 1, column: 1), message: "x"),
      ConfigError(file: "a", position: ConfigError.Position(line: 2, column: 1), message: "y"),
    ]
    let loaded = state.send(.configLoaded(config, errors: errors))
    #expect(loaded.contains(.reply(request, .failure(.configErrors(errors)))))
    #expect(state.config == config)
    #expect(state.configErrors == errors)
  }

  @Test func reloadingWithoutTheCurrentModeReturnsToMain() throws {
    var state = CoreState.make()
    try state.run("mode service")
    let config = gaplessConfig.with { $0.modes.removeAll { $0.name == serviceMode } }
    let effects = state.send(.configLoaded(config))
    #expect(state.mode == ModeName.main)
    #expect(effects.contains(.registerHotkeys(config.bindings(in: ModeName.main).map(\.hotkey))))
  }

  @Test func reloadingMovesHiddenWorkspacesToTheirNewMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("move-to-workspace web")
    state.send(
      .configLoaded(
        gaplessConfig.with { $0.workspaces = [WorkspaceSettings(name: "web", monitor: .secondary)] }
      ))
    #expect(state.workspaces["web"]?.monitor == rightMonitor.id)
    try state.run("workspace web")
    #expect(state.visibleWorkspaces[rightMonitor.id] == "web")
    #expect(state.frame(of: 1) == Rect(x: 1000, y: 0, width: 800, height: 600))
  }

  @Test func theMenuBarFollowsTheReloadedConfig() {
    var state = CoreState.make()
    #expect(state.presentation.status.menuBarStyle == .names)
    state.send(.configLoaded(gaplessConfig.with { $0.menuBar.style = .icon }))
    #expect(state.presentation.status.menuBarStyle == .icon)
    #expect(state.presentation.status.groups.isEmpty)
  }

  @Test func aBatchAnnouncesOnlyTheLastReload() {
    var state = CoreState.make()
    let error = ConfigError(file: "hitagi.toml", message: "broken")
    let effects = reduce(&state, [.configFailed(error), .configLoaded(gaplessConfig)])
    let announced = effects.filter { if case .configReloaded = $0 { true } else { false } }
    #expect(announced == [.configReloaded(errors: [])])
  }

  @Test func failingCommandsReplyAtOnce() {
    var state = CoreState.make()
    let effects = state.send(
      .command(CommandRequest(id: request, commands: [.mode("missing"), .reloadConfig])))
    #expect(effects.contains(.reply(request, .failure(.unknownMode("missing")))))
    #expect(!effects.contains(.reloadConfig))
  }

  @Test func brokenConfigAtStartupRunsTheInitialConfig() {
    var state = CoreState(config: gaplessConfig)
    let effects = state.send(.configFailed(ConfigError(file: "hitagi.toml", message: "broken")))
    #expect(
      effects.contains(
        .registerHotkeys(gaplessConfig.bindings(in: ModeName.main).map(\.hotkey))))
  }
}
