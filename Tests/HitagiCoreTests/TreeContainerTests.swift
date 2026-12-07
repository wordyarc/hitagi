import Testing

@testable import HitagiCore

let keptContainersConfig = gaplessConfig.with { $0.layout.tree.normalizes = false }

struct SplitTests {
  @Test func splitWrapsTheWindowSoTheNextOneOpensAlongIt() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try state.run("split vertical")
    #expect(state.tree() == "h[1 v[2]]")
    state.open(3)
    #expect(state.tree() == "h[1 v[2 3]]")
    #expect(state.frame(of: 3) == Rect(x: 500, y: 300, width: 500, height: 300))
  }

  @Test func splitTurnsTheContainerOfAnOnlyChild() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1])
    try state.run("split vertical")
    #expect(state.tree() == "v[1]")
    state.open(2)
    #expect(state.tree() == "v[1 2]")
  }

  @Test func splitToggleGoesAcrossTheParent() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try state.run("split toggle")
    #expect(state.tree() == "h[1 v[2]]")
    try state.run("split toggle")
    #expect(state.tree() == "h[1 h[2]]")
  }

  @Test func containersStayUntilTheyAreEmpty() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try state.run("split vertical")
    state.open(3)
    state.send(.windowDestroyed(window(3)))
    #expect(state.tree() == "h[1 v[2]]")
    state.send(.windowDestroyed(window(2)))
    #expect(state.tree() == "h[1]")
  }

  @Test func splitNeedsContainersThatStay() throws {
    var state = CoreState.make(windows: [1, 2])
    #expect(
      try state.result(of: "split vertical")
        == .failure(.needsSetting(command: "split", setting: "normalize = false in [layout.tree]")))
    #expect(state.tree() == "h[1 2]")
  }

  @Test func splitNeedsTheTreeLayout() throws {
    var state = CoreState.make(
      config: keptContainersConfig.with { $0.layout.defaultKind = .dwindle }, windows: [1, 2])
    #expect(
      try state.result(of: "split vertical")
        == .failure(.needsLayout(command: "split", layout: .tree, current: .dwindle)))
  }
}

struct TreeOrientationTests {
  @Test func turningANestedContainerTurnsItsAncestorsToo() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    #expect(state.tree() == "h[1 v[2 3]]")
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "v[1 h[2 3]]")
  }

  @Test func withoutNormalizationOnlyTheContainerTurns() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try state.run("split vertical")
    state.open(3)
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "h[1 h[2 3]]")
  }

  @Test func reloadingWithNormalizationFlattensTheTree() throws {
    var state = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try state.run("split vertical")
    state.send(.configLoaded(gaplessConfig))
    #expect(state.tree() == "h[1 2]")
  }
}

struct TabTests {
  private func tabbed(_ windows: [UInt32], config: Config = gaplessConfig) throws -> CoreState {
    var state = CoreState.make(config: config, windows: windows)
    try state.run("container-layout tabbed")
    return state
  }

  @Test func tabsShowOnlyTheActiveWindowUnderTheirBar() throws {
    var state = CoreState.make(windows: [1, 2])
    let effects = try state.run("container-layout tabbed")
    #expect(state.tree() == "th[1 2]")
    #expect(state.frame(of: 2) == Rect(x: 0, y: 24, width: 1000, height: 576))
    #expect(state.frame(of: 1) == nil)
    guard case .hidden? = placements(in: effects)[window(1)] else {
      Issue.record("the inactive tab isn't hidden")
      return
    }
    #expect(
      state.presentation.tabBars == [
        TabBar(
          frame: Rect(x: 0, y: 0, width: 1000, height: 24), orientation: .horizontal,
          tabs: [
            TabBar.Tab(window: window(1), title: "Window 1", isActive: false),
            TabBar.Tab(window: window(2), title: "Window 2", isActive: true),
          ])
      ])
  }

  @Test func stackedTabsTakeARowEach() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("container-layout stacked")
    #expect(state.tree() == "tv[1 2 3]")
    #expect(state.frame(of: 3) == Rect(x: 0, y: 72, width: 1000, height: 528))
    #expect(state.presentation.tabBars.map(\.frame) == [Rect(x: 0, y: 0, width: 1000, height: 72)])
  }

  @Test func focusMovesAlongTheBar() throws {
    var state = try tabbed([1, 2])
    try state.run("focus left")
    #expect(state.focusedWindow == window(1))
    #expect(state.frame(of: 1) != nil)
    #expect(state.frame(of: 2) == nil)
  }

  @Test func focusEntersTabsAtTheActiveOne() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    try state.run("container-layout tabbed")
    #expect(state.tree() == "h[1 th[2 3]]")
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    try state.run("focus right")
    #expect(state.focusedWindow == window(3))
  }

  @Test func minimizingTheFocusedTabShowsTheTabThatTakesTheFocus() throws {
    var state = CoreState.make(windows: [1, 3, 4])
    try state.run("join-with left")
    try state.run("focus parent")
    try state.run("focus parent")
    try state.run("container-layout tabbed")
    #expect(state.tree() == "th[1 v[3 4]]")
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    state.send(.windowMinimizedChanged(window(3), isMinimized: true))
    #expect(state.focusedWindow == window(1))
    #expect(state.frame(of: 1) != nil)
    #expect(state.frame(of: 4) == nil)
  }

  @Test func newWindowsOpenAsTabs() throws {
    var state = try tabbed([1, 2])
    state.send(.windowCreated(info(3)))
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    #expect(state.tree() == "th[1 2 3]")
    #expect(state.frame(of: 3) != nil)
    #expect(state.frame(of: 2) == nil)
  }

  @Test func containerLayoutCyclesThroughTheGivenLayouts() throws {
    var state = try tabbed([1, 2])
    try state.run("container-layout tabbed stacked tiles")
    #expect(state.tree() == "tv[1 2]")
    try state.run("container-layout tabbed stacked tiles")
    #expect(state.tree() == "h[1 2]")
  }

  @Test func tabsGiveBackTheSplitTheyCameFromAsInI3() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("orientation horizontal vertical")
    try state.run("container-layout tabbed")
    try state.run("orientation horizontal vertical")
    #expect(state.tree() == "v[1 2]")
    try state.run("orientation horizontal vertical")
    try state.run("container-layout stacked")
    try state.run("container-layout tiles")
    #expect(state.tree() == "h[1 2]")
  }

  @Test func tilesTurnIntoTabsAlongTheirOrientationAsAccordionsInAeroSpace() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("container-layout tabbed stacked")
    #expect(state.tree() == "th[1 2]")
    try state.run("orientation vertical")
    try state.run("container-layout tabbed stacked")
    #expect(state.tree() == "tv[1 2]")
    try state.run("container-layout tabbed stacked")
    #expect(state.tree() == "th[1 2]")
  }

  @Test func tabsKeepTheirBarWhateverSplitTheyRemember() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("orientation vertical")
    try state.run("container-layout tabbed")
    #expect(state.presentation.tabBars.map(\.orientation) == [.horizontal])
    #expect(state.presentation.tabBars.map(\.frame.height) == [24])
    try state.run("focus left")
    #expect(state.focusedWindow == window(1))
  }

  @Test func nestedTabsKeepTheirOrientationWhenNormalized() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    try state.run("container-layout tabbed")
    #expect(state.tree() == "h[1 th[2 3]]")
    try state.run("container-layout tiles")
    #expect(state.tree() == "h[1 v[2 3]]")
  }

  @Test func resizingInsideTabsResizesTheGroup() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    try state.run("container-layout tabbed")
    try state.run("resize width +100")
    #expect(state.frame(of: 3)?.width == 600)
    try state.run("resize height -100")
    #expect(state.frame(of: 3)?.height == 576)
  }

  @Test func aGroupLeftWithOneTabDissolvesOnlyWhenNormalized() throws {
    var normalized = CoreState.make(windows: [1, 2, 3])
    try normalized.run("join-with left")
    try normalized.run("container-layout tabbed")
    normalized.send(.windowDestroyed(window(3)))
    #expect(normalized.tree() == "h[1 2]")
    #expect(normalized.presentation.tabBars.isEmpty)
    var kept = CoreState.make(config: keptContainersConfig, windows: [1, 2])
    try kept.run("split vertical")
    try kept.run("container-layout tabbed")
    kept.open(3)
    kept.send(.windowDestroyed(window(3)))
    #expect(kept.tree() == "h[1 th[2]]")
    #expect(kept.presentation.tabBars.map(\.tabs.count) == [1])
  }

  @Test func aFullscreenWindowHidesTheBar() throws {
    var state = try tabbed([1, 2])
    try state.run("fullscreen")
    #expect(state.presentation.tabBars.isEmpty)
    try state.run("fullscreen")
    #expect(state.presentation.tabBars.count == 1)
  }

  @Test func retitledWindowsRetitleTheirTabs() throws {
    var state = try tabbed([1, 2])
    state.send(.windowTitleChanged(window(1), "Notes"))
    #expect(state.presentation.tabBars.first?.tabs.first?.title == "Notes")
    state.send(.windowTitleChanged(window(1), ""))
    #expect(state.presentation.tabBars.first?.tabs.first?.title == "Example")
  }

  @Test func containerLayoutNeedsTheTreeLayout() throws {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.layout.defaultKind = .dwindle }, windows: [1, 2])
    #expect(
      try state.result(of: "container-layout tabbed")
        == .failure(.needsLayout(command: "container-layout", layout: .tree, current: .dwindle)))
  }
}

struct SelectionTests {
  private func nested() throws -> CoreState {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    #expect(state.tree() == "h[1 v[2 3]]")
    return state
  }

  @Test func focusParentOutlinesTheContainer() throws {
    var state = try nested()
    try state.run("focus parent")
    #expect(
      state.presentation.selection
        == SelectionOutline(
          frame: Rect(x: 500, y: 0, width: 500, height: 600), windows: [window(2), window(3)]))
    try state.run("focus child")
    #expect(state.presentation.selection == nil)
  }

  @Test func aFullscreenWindowHidesTheSelection() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("fullscreen")
    #expect(state.presentation.selection == nil)
  }

  @Test func focusParentStopsBelowTheWorkspace() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("focus parent")
    #expect(state.presentation.selection?.frame == Rect(x: 500, y: 0, width: 500, height: 600))
    try state.run("focus child")
    #expect(state.presentation.selection == nil)
  }

  @Test func movingTheSelectionMovesTheContainer() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("move left")
    #expect(state.tree() == "h[v[2 3] 1]")
    #expect(state.presentation.selection?.frame == Rect(x: 0, y: 0, width: 500, height: 600))
  }

  @Test func resizingTheSelectionResizesTheContainer() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("resize smart +100")
    #expect(state.frame(of: 3) == Rect(x: 400, y: 300, width: 600, height: 300))
  }

  @Test func layoutCommandsApplyAroundTheSelection() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("container-layout tabbed")
    #expect(state.tree() == "th[1 v[2 3]]")
  }

  @Test func focusLeavesTheSelectionInItsDirection() throws {
    var state = try nested()
    try state.run("focus parent")
    try state.run("focus up")
    #expect(state.focusedWindow == window(3))
    try state.run("focus left")
    #expect(state.focusedWindow == window(1))
    #expect(state.presentation.selection == nil)
  }

  @Test func focusingAnotherWindowDropsTheSelection() throws {
    var state = try nested()
    try state.run("focus parent")
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    #expect(state.presentation.selection == nil)
    try state.run("move up")
    #expect(state.tree() == "h[1 v[3 2]]")
  }

  @Test func focusParentNeedsTheTreeLayout() throws {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.layout.defaultKind = .scroll }, windows: [1, 2])
    #expect(
      try state.result(of: "focus parent")
        == .failure(.needsLayout(command: "focus parent", layout: .tree, current: .scroll)))
  }

  @Test func focusParentNeedsATiledWindow() throws {
    var state = try nested()
    try state.run("float on")
    #expect(
      try state.result(of: "focus parent")
        == .failure(.needsTiledWindow(command: "focus parent")))
    #expect(state.presentation.selection == nil)
  }

  @Test func focusParentSelectsAboveTheGivenWindow() throws {
    var state = try nested()
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    state.send(.command(CommandRequest(commands: [.tree(.focusParent)], window: window(2))))
    #expect(state.focusedWindow == window(2))
    #expect(state.presentation.selection?.windows == [window(2), window(3)])
  }
}

struct ConcealedTabTests {
  @Test func pausingRevealsHiddenTabsWhereTheirGroupIs() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("container-layout tabbed")
    let effects = try state.run("enable off")
    #expect(
      placements(in: effects)[window(1)] == .frame(Rect(x: 0, y: 24, width: 1000, height: 576)))
    #expect(state.presentation.tabBars.isEmpty)
  }
}
