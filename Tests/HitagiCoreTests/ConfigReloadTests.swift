import Testing

@testable import HitagiConfig
@testable import HitagiCore

struct ConfigReloadTests {
  private let request = RequestID(rawValue: 7)

  @Test func reloadRepliesOnceTheConfigIsLoaded() {
    var state = CoreState.make()
    let requested = state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    #expect(requested.contains(.reloadConfig))
    #expect(!requested.contains { if case .reply = $0 { true } else { false } })
    let before = state.presentation
    let loaded = state.send(.configLoaded(gaplessConfig))
    #expect(loaded.contains(.reply(request, .success)))
    #expect(state.presentation.changes(since: before).contains(.configReloaded(errors: [])))
  }

  @Test func failedReloadKeepsTheConfigAndReportsTheError() {
    var state = CoreState.make()
    state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    let before = state.presentation
    let errors = ["hitagi.toml:1:1: Expected a value"]
    let failed = state.send(.configFailed(errors[0]))
    #expect(failed.contains(.reply(request, .failure(.configErrors(errors)))))
    #expect(state.presentation.changes(since: before).contains(.configReloaded(errors: errors)))
    #expect(state.config == gaplessConfig)
    #expect(state.configErrors == ["hitagi.toml:1:1: Expected a value"])
    state.send(.configLoaded(gaplessConfig))
    #expect(state.configErrors.isEmpty)
  }

  @Test func skippedSettingsApplyTheRestAndReportEachError() {
    var state = CoreState.make()
    state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    let config = gaplessConfig.with { $0.innerGap = 3 }
    let loaded = state.send(.configLoaded(config, errors: ["a:1:1: x", "a:2:1: y"]))
    #expect(loaded.contains(.reply(request, .failure(.configErrors(["a:1:1: x", "a:2:1: y"])))))
    #expect(state.config == config)
    #expect(state.configErrors == ["a:1:1: x", "a:2:1: y"])
  }

  @Test func failingCommandsReplyAtOnce() {
    var state = CoreState.make()
    let effects = state.send(
      .command(CommandRequest(id: request, commands: [.mode("missing"), .reloadConfig])))
    #expect(effects.contains(.reply(request, .failure(.unknownMode("missing")))))
    #expect(!effects.contains(.reloadConfig))
  }

  @Test func brokenConfigAtStartupFallsBackToDefaults() {
    var state = CoreState(config: .default)
    let effects = state.send(.configFailed("broken"))
    #expect(
      effects.contains(
        .registerHotkeys(Config.default.bindings(in: ModeName.main).map(\.hotkey))))
  }
}
