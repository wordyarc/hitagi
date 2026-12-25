import Testing

@testable import HitagiCore

struct FloatingFocusTests {
  func stateWithFloatingWindow() throws -> CoreState {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("float on")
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
    #expect(effects.contains(.app(pid, .focus(window(3), state.revision))))
    try state.run("focus floating tiling")
    #expect(state.focusedWindow == window(1))
  }

  @Test func focusingTheCurrentKindKeepsTheWindow() throws {
    var state = try stateWithFloatingWindow()
    let effects = try state.run("focus tiling")
    #expect(effects == [.app(pid, .focus(window(1), state.revision))])
    #expect(state.focusedWindow == window(1))
  }

  @Test func directionalFocusBetweenFloatingWindowsPrefersWindowsInLine() throws {
    var state = CoreState.make()
    for (raw, x, y): (UInt32, Double, Double) in [
      (1, 100, 250), (2, 200, 350), (3, 350, 250), (4, 100, 450),
    ] {
      state.send(
        .windowCreated(
          info(raw, frame: Rect(x: x, y: y, width: 100, height: 100), subrole: "AXDialog")))
    }
    try state.run("focus --window-id 1")
    try state.run("focus up")
    #expect(state.focusedWindow == window(1))
    try state.run("focus right")
    #expect(state.focusedWindow == window(3))
    try state.run("focus --window-id 1")
    try state.run("focus down")
    #expect(state.focusedWindow == window(4))
  }

  @Test func minimizedWindowsAreNotFocusedByKind() throws {
    var state = try stateWithFloatingWindow()
    state.send(.windowMinimizedChanged(window(3), isMinimized: true))
    #expect(try state.result(of: "focus floating") == .failure(.noWindowToFocus(.floating)))
  }

  @Test func aMissingKindFails() throws {
    var state = CoreState.make(windows: [1])
    let effects = state.send(.hotkeyPressed(Hotkey(.option, .space)))
    #expect(effects.contains(.hotkeyFailed(Hotkey(.option, .space), .noWindowToFocus(.floating))))
    #expect(state.focusedWindow == window(1))
  }

  @Test func anEmptyTilingLayerStillReachesFloatingWindows() throws {
    var state = CoreState.make(windows: [1])
    try state.run("float on")
    try state.run("workspace 2")
    try state.run("workspace 1")
    try state.run("focus floating")
    #expect(state.focusedWindow == window(1))
  }
}
