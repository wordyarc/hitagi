import Testing

@testable import HitagiCore

struct StackBarTests {
  let config = gaplessConfig.with {
    $0.minTileWidth = 400
    $0.accordionTabHeight = 24
  }

  func bars(in effects: [Effect]) -> [StackBar]? {
    effects.lazy.compactMap { if case .showStackBars(let bars) = $0 { bars } else { nil } }.first
  }

  @Test func narrowTilesShowTheirStack() {
    var state = CoreState.make(config: config, windows: [1, 2])
    let effects = state.send(.windowCreated(info(3)))
    #expect(state.tree() == "h[1 va[2 3]]")
    #expect(
      bars(in: effects) == [
        StackBar(
          frame: Rect(x: 500, y: 0, width: 500, height: 48),
          orientation: .vertical,
          tabs: [
            StackBar.Tab(window: window(2), title: "Window 2", isActive: true),
            StackBar.Tab(window: window(3), title: "Window 3", isActive: false),
          ])
      ])
    #expect(state.frame(of: 2) == Rect(x: 500, y: 48, width: 500, height: 522))
  }

  @Test func horizontalStacksShowOneRowOfTabs() throws {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.accordionTabHeight = 24 }, windows: [1, 2, 3])
    try state.run("layout h_accordion")
    #expect(state.tree() == "ha[1 2 3]")
    #expect(state.stackBars.map(\.frame) == [Rect(x: 0, y: 0, width: 1000, height: 24)])
    #expect(state.stackBars.map(\.orientation) == [.horizontal])
  }

  @Test func tabsFollowTheKeysThatSwitchThem() throws {
    var state = CoreState.make(config: config, windows: [1, 2, 3])
    try state.run("focus --window-id 2")
    try state.run("focus down")
    #expect(state.focusedWindow == window(3))
    #expect(state.stackBars.first?.tabs.map(\.isActive) == [false, true])
    #expect(state.stackBars.first?.orientation == .vertical)
  }

  @Test func focusMovesTheActiveTab() {
    var state = CoreState.make(config: config, windows: [1, 2, 3])
    let effects = state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(bars(in: effects)?.first?.tabs.map(\.isActive) == [true, false])
    #expect(bars(in: state.send(.windowTitleChanged(window(1), "x"))) == nil)
  }

  @Test func hiddenWorkspacesAndDisabledTabsShowNoBars() throws {
    var state = CoreState.make(config: config, windows: [1, 2, 3])
    #expect(bars(in: try state.run("workspace 2")) == [])
    let untabbed = gaplessConfig.with { $0.minTileWidth = 400 }
    let plain = CoreState.make(config: untabbed, windows: [1, 2, 3])
    #expect(plain.stackBars.isEmpty)
    #expect(plain.frame(of: 2)?.minY == 0)
  }

  @Test func untitledWindowsUseTheAppName() {
    var state = CoreState.make(config: config, windows: [1, 2, 3])
    state.send(.windowTitleChanged(window(3), ""))
    #expect(state.stackBars.first?.tabs.last?.title == "Example")
  }
}
