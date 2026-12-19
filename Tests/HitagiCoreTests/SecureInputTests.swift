import Testing

@testable import HitagiCore

struct SecureInputTests {
  private let bound = [
    "alt-2", "alt-p", "ctrl-alt-p", "cmd-alt-3", "ctrl-4", "f13", "alt-0", "alt-shift-semicolon",
  ]
  private let copies = ["ctrl-alt-2", "ctrl-f13", "ctrl-alt-0", "ctrl-alt-shift-semicolon"]

  @Test func secureInputAddsControlToEveryHotkeyWithoutControlOrCommand() throws {
    var state = CoreState.make(config: try secureInputConfig())
    let effects = state.send(.secureInputChanged(isEnabled: true))
    #expect(state.isSecureInputEnabled)
    #expect(effects == [.registerHotkeys(try hotkeys(bound + copies))])
  }

  @Test func controlCopyRunsTheBindingItCopies() throws {
    var state = CoreState.make(config: try secureInputConfig(), windows: [1])
    state.send(.secureInputChanged(isEnabled: true))
    state.send(.hotkeyPressed(try Hotkey(parsing: "ctrl-alt-2")))
    #expect(state.focusedWorkspace == "2")
    state.send(.hotkeyPressed(try Hotkey(parsing: "alt-p")))
    #expect(state.focusedWorkspace == "P")
  }

  @Test func explicitBindingWinsOverControlCopy() throws {
    var state = CoreState.make(config: try secureInputConfig(), windows: [1])
    state.send(.secureInputChanged(isEnabled: true))
    state.send(.hotkeyPressed(try Hotkey(parsing: "ctrl-alt-p")))
    #expect(state.focusedWorkspace == "Q")
  }

  @Test func copiesGoAwayWhenSecureInputEnds() throws {
    var state = CoreState.make(config: try secureInputConfig(), windows: [1])
    state.send(.secureInputChanged(isEnabled: true))
    let effects = state.send(.secureInputChanged(isEnabled: false))
    #expect(effects == [.registerHotkeys(try hotkeys(bound))])
    #expect(state.send(.hotkeyPressed(try Hotkey(parsing: "ctrl-alt-2"))).isEmpty)
    #expect(state.focusedWorkspace == "1")
  }

  @Test func repeatingTheSameStateRegistersNothing() throws {
    var state = CoreState.make(config: try secureInputConfig())
    #expect(state.send(.secureInputChanged(isEnabled: false)).isEmpty)
    state.send(.secureInputChanged(isEnabled: true))
    #expect(state.send(.secureInputChanged(isEnabled: true)).isEmpty)
  }

  @Test func whilePausedOnlyBindingsThatRunEnableGetCopies() throws {
    var state = CoreState.make(config: try secureInputConfig())
    try state.run("enable off")
    let effects = state.send(.secureInputChanged(isEnabled: true))
    #expect(effects == [.registerHotkeys(try hotkeys(["alt-0", "ctrl-alt-0"]))])
  }

  @Test func enteringModeRegistersCopiesOfItsBindings() throws {
    var state = CoreState.make(config: try secureInputConfig())
    state.send(.secureInputChanged(isEnabled: true))
    let effects = state.send(.hotkeyPressed(try Hotkey(parsing: "ctrl-alt-shift-semicolon")))
    #expect(state.mode == serviceMode)
    #expect(effects.contains(.registerHotkeys(try hotkeys(["escape", "ctrl-escape"]))))
  }

  @Test func copiesWaitForTheFirstConfig() throws {
    let config = try secureInputConfig()
    var state = CoreState(config: config)
    #expect(state.send(.secureInputChanged(isEnabled: true)).isEmpty)
    let loaded = state.send(.configLoaded(config))
    #expect(loaded.contains(.registerHotkeys(try hotkeys(bound + copies))))
  }

  private func secureInputConfig() throws -> Config {
    let main = try bindings([
      ("alt-2", "workspace 2"), ("alt-p", "workspace P"), ("ctrl-alt-p", "workspace Q"),
      ("cmd-alt-3", "workspace 3"), ("ctrl-4", "workspace 4"), ("f13", "workspace 5"),
      ("alt-0", "enable toggle"), ("alt-shift-semicolon", "mode service"),
    ])
    let service = try bindings([("escape", "mode main")])
    return gaplessConfig.with {
      $0.modes = [
        BindingMode(name: ModeName.main, bindings: main),
        BindingMode(name: serviceMode, bindings: service),
      ]
    }
  }

  private func bindings(_ pairs: [(String, String)]) throws -> [Keybinding] {
    try pairs.map { hotkey, command in
      Keybinding(try Hotkey(parsing: hotkey), try Command.parse(command))
    }
  }

  private func hotkeys(_ names: [String]) throws -> [Hotkey] {
    try names.map { try Hotkey(parsing: $0) }
  }
}
