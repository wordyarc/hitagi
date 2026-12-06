import Testing

@testable import HitagiConfig
@testable import HitagiCore

struct FeedbackTests {
  @Test func statusListsWorkspacesByMonitor() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("move-to-workspace 3")
    #expect(
      state.monitorStatuses == [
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
      state.monitorStatuses.first?.workspaces.first?.apps == ["com.example.other", "Example"])
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    #expect(
      state.monitorStatuses.first?.workspaces.first?.apps == ["Example", "com.example.other"])
  }

  @Test func failedHotkeysAreReported() {
    let move = Hotkey([.option, .shift], .h)
    let config = gaplessConfig.with {
      $0.modes = [
        BindingMode(name: Config.mainMode, bindings: [Keybinding(move, [.edit(.move(.left))])])
      ]
    }
    var empty = CoreState.make(config: config)
    #expect(empty.send(.hotkeyPressed(move)) == [.hotkeyFailed(move, "No window is focused")])
    #expect(empty.send(.hotkeyPressed(Hotkey(.option, .z))).isEmpty)

    var occupied = CoreState.make(config: config, windows: [1])
    #expect(occupied.send(.hotkeyPressed(move)).isEmpty)
  }
}
