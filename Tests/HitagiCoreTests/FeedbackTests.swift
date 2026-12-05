import Testing

@testable import HitagiCore

struct FeedbackTests {
  @Test func statusListsWorkspacesByMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("move-node-to-workspace 3")
    #expect(
      state.status.monitors == [
        MonitorStatus(
          name: "Built-in",
          workspaces: [
            WorkspaceStatus(name: "1", apps: ["Example"], isVisible: true, isFocused: true),
            WorkspaceStatus(name: "3", apps: ["Example"], isVisible: false, isFocused: false),
          ]),
        MonitorStatus(
          name: "External",
          workspaces: [
            WorkspaceStatus(name: "2", apps: [], isVisible: true, isFocused: false)
          ]),
      ])
  }

  @Test func statusNamesEachAppOnceByRecentFocus() {
    let other = ProcessID(rawValue: 200)
    var state = CoreState.make(windows: [1, 2])
    state.send(.appLaunched(App(pid: other, bundleID: "com.example.other", name: "")))
    state.send(
      .windowCreated(
        WindowInfo(
          id: window(3), pid: other, title: "", subrole: "AXStandardWindow",
          frame: Rect(x: 10, y: 10, width: 300, height: 200))))
    state.send(.focusObserved(other, window(3), afterRevision: state.revision))
    #expect(
      state.status.monitors.first?.workspaces.first?.apps == ["com.example.other", "Example"])
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    #expect(
      state.status.monitors.first?.workspaces.first?.apps == ["Example", "com.example.other"])
  }

  @Test func failedHotkeysAreReported() {
    let move = Hotkey([.option, .shift], .h)
    let config = gaplessConfig.with {
      $0.modes = [BindingMode(name: Config.mainMode, bindings: [Keybinding(move, [.move(.left)])])]
    }
    var empty = CoreState.make(config: config)
    #expect(empty.send(.hotkeyPressed(move)) == [.hotkeyFailed(move, "No window is focused")])
    #expect(empty.send(.hotkeyPressed(Hotkey(.option, .z))).isEmpty)

    var occupied = CoreState.make(config: config, windows: [1])
    #expect(occupied.send(.hotkeyPressed(move)).isEmpty)
  }

  @Test func commandsThatMoveTheFocusFlashTheNewWindow() throws {
    let focusLeft = Hotkey(.option, .h)
    let config = gaplessConfig.with {
      $0.flashesFocus = true
      $0.modes = [
        BindingMode(name: Config.mainMode, bindings: [Keybinding(focusLeft, [.focus(.left)])])
      ]
    }
    var state = CoreState.make(config: config, windows: [1, 2])
    let left = Rect(x: 0, y: 0, width: 500, height: 600)
    let right = Rect(x: 500, y: 0, width: 500, height: 600)
    #expect(state.send(.hotkeyPressed(focusLeft)).filter(\.isFlash) == [.flashFocus(left)])
    #expect(try state.run("focus right").filter(\.isFlash) == [.flashFocus(right)])
    #expect(try state.run("workspace 2").filter(\.isFlash).isEmpty)
    #expect(try state.run("workspace 1").filter(\.isFlash) == [.flashFocus(right)])
    #expect(
      state.send(.focusObserved(pid, window(1), afterRevision: state.revision)).filter(\.isFlash)
        .isEmpty)
  }

  @Test func flashingCanBeTurnedOff() throws {
    var state = CoreState.make(windows: [1, 2])
    #expect(try state.run("focus left").filter(\.isFlash).isEmpty)
  }
}

extension Effect {
  fileprivate var isFlash: Bool {
    if case .flashFocus = self { true } else { false }
  }
}
