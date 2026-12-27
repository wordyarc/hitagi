import Testing

@testable import HitagiCore

struct BindingStateTests {
  @Test(arguments: [false, true])
  func projectedModeFollowsTheReducerEvenWhenFullscreenFails(hasWindow: Bool) throws {
    var state = CoreState.make(windows: hasWindow ? [1] : [])
    var projected = state.bindingState
    for key in [Hotkey([.option, .shift], .semicolon), Hotkey([], .f)] {
      let binding = try #require(state.activeBindings.first { $0.hotkey == key })
      projected = projected.afterPressing(binding, in: state.config)
      state.send(.hotkeyPressed(key))
      #expect(projected == state.bindingState)
    }
    #expect(projected.mode == .main)
    #expect(state.workspaces[state.focusedWorkspace]?.fullscreenWindow == state.focusedWindow)
  }

  @Test func projectionFollowsEveryEnableAndIgnoresUnknownModes() throws {
    let toggle = Hotkey(.option, .p)
    let config = gaplessConfig.with {
      $0.modes[0].bindings.append(
        Keybinding(
          toggle,
          [
            .mode("missing"), .enable(.off), .enable(.toggle), .enable(.toggle),
          ]))
    }
    var state = CoreState.make(config: config)
    let binding = try #require(state.activeBindings.first { $0.hotkey == toggle })
    let projected = state.bindingState.afterPressing(binding, in: config)
    state.send(.hotkeyPressed(toggle))
    #expect(projected == state.bindingState)
    #expect(projected.mode == .main)
    #expect(!projected.isEnabled)
    #expect(projected.bindings(in: config, secureInput: false) == [binding])
  }
}
