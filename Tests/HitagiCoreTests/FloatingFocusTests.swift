import Testing

@testable import HitagiCore

struct FloatingFocusTests {
  func stateWithFloatingWindow() throws -> CoreState {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("layout floating")
    try state.run("focus --window-id 1")
    return state
  }

  @Test func directionalFocusNeverReachesAFloatingWindow() throws {
    var state = try stateWithFloatingWindow()
    for direction in ["left", "right", "up", "down", "right", "right"] {
      try state.run("focus \(direction)")
      #expect(state.focusedWindow != window(3))
    }
  }

  @Test func togglingFocusesTheMostRecentWindowOfTheOtherKind() throws {
    var state = try stateWithFloatingWindow()
    let effects = try state.run("focus floating tiling")
    #expect(state.focusedWindow == window(3))
    #expect(effects.contains(.focus(window(3), pid, state.revision)))
    try state.run("focus floating tiling")
    #expect(state.focusedWindow == window(1))
  }

  @Test func focusingTheCurrentKindChangesNothing() throws {
    var state = try stateWithFloatingWindow()
    #expect(try state.run("focus tiling").isEmpty)
    #expect(state.focusedWindow == window(1))
  }

  @Test func aMissingKindFails() throws {
    var state = CoreState.make(windows: [1])
    let effects = state.send(.hotkeyPressed(Hotkey(.option, .space)))
    #expect(effects.contains(.hotkeyFailed(Hotkey(.option, .space), "No floating window to focus")))
    #expect(state.focusedWindow == window(1))
  }

  @Test func anEmptyTilingLayerStillReachesFloatingWindows() throws {
    var state = CoreState.make(windows: [1])
    try state.run("layout floating")
    try state.run("workspace 2")
    try state.run("workspace 1")
    try state.run("focus floating")
    #expect(state.focusedWindow == window(1))
  }
}
