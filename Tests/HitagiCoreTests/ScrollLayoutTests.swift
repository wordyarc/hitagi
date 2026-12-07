import Testing

@testable import HitagiCore

private let scrollConfig = gaplessConfig.with { $0.layout.defaultKind = .scroll }

private func opened(
  _ raws: [UInt32], config: Config = scrollConfig, monitors: [Monitor] = [mainMonitor]
) -> (CoreState, [WindowID: Placement]) {
  var state = CoreState.make(config: config, monitors: monitors)
  var screen: [WindowID: Placement] = [:]
  for raw in raws {
    screen.merge(placements(in: state.open(raw))) { $1 }
  }
  return (state, screen)
}

struct ScrollLayoutTests {
  @Test func newWindowsOpenRightOfTheFocusedColumnAndColumnsOutOfViewAreParked() {
    let (state, screen) = opened([1, 2, 3])
    #expect(state.tree() == "s[1 | 2 | 3]")
    #expect(state.frame(of: 1) == nil)
    #expect(screen[window(1)] == .frame(Rect(x: -499, y: 0, width: 500, height: 600)))
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 3) == Rect(x: 500, y: 0, width: 500, height: 600))
  }

  @Test func focusingAParkedWindowScrollsItsColumnIntoView() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    try state.run("focus left")
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 500, height: 600))
    let effects = try state.run("focus left")
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600)),
        window(2): .frame(Rect(x: 500, y: 0, width: 500, height: 600)),
        window(3): .frame(Rect(x: 999, y: 0, width: 500, height: 600)),
      ])
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    #expect(state.frame(of: 3) == Rect(x: 500, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 1) == nil)
  }

  @Test func partlyVisibleColumnsStayWhereTheStripPutsThem() throws {
    var state = CoreState.make(
      config: scrollConfig.with { $0.layout.scroll.columnWidth = 0.6 }, windows: [1, 2])
    #expect(state.frame(of: 1) == Rect(x: -200, y: 0, width: 600, height: 600))
    try state.run("focus left")
    #expect(state.frame(of: 2) == Rect(x: 600, y: 0, width: 600, height: 600))
  }

  @Test func columnsFacingAnotherMonitorStayInsideTheirOwn() throws {
    var partly = CoreState.make(
      config: scrollConfig.with { $0.layout.scroll.columnWidth = 0.6 },
      monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try partly.run("focus left")
    #expect(partly.frame(of: 1) == Rect(x: 0, y: 0, width: 600, height: 600))
    #expect(partly.frame(of: 2) == Rect(x: 400, y: 0, width: 600, height: 600))

    var (parked, screen) = opened([1, 2, 3], monitors: [mainMonitor, rightMonitor])
    #expect(screen[window(1)] == .frame(Rect(x: -499, y: 0, width: 500, height: 600)))
    screen.merge(placements(in: try parked.run("focus left"))) { $1 }
    screen.merge(placements(in: try parked.run("focus left"))) { $1 }
    #expect(parked.frame(of: 3) == nil)
    #expect(screen[window(3)] == .frame(Rect(x: 500, y: 0, width: 500, height: 600)))
    #expect(parked.presentation.covers.isEmpty)
  }

  @Test func sliversOfParkedColumnsAreCoveredAtTheEdgeOfTheirMonitor() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    #expect(
      state.presentation.covers == [
        ParkingCover(
          monitor: mainMonitor.id, side: .left, frame: Rect(x: 0, y: 0, width: 1, height: 600),
          windows: [window(1)])
      ])
    try state.run("focus left")
    try state.run("focus left")
    #expect(
      state.presentation.covers == [
        ParkingCover(
          monitor: mainMonitor.id, side: .right,
          frame: Rect(x: 999, y: 0, width: 1, height: 600), windows: [window(3)])
      ])
    try state.run("enable off")
    #expect(state.presentation.covers.isEmpty)
  }

  @Test func pausingBringsEveryColumnInsideItsMonitor() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    let paused = try state.run("enable off")
    #expect(
      placements(in: paused) == [window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600))])
  }

  @Test func consumeOrExpelAndColumnWidthWorkOnTheFocusedWindow() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    try state.run("consume-or-expel left")
    #expect(state.tree() == "s[1 | 2 3]")
    #expect(state.focusedWindow == window(3))
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 500, height: 300))
    #expect(state.frame(of: 3) == Rect(x: 0, y: 300, width: 500, height: 300))
    try state.run("column-width 100%")
    #expect(state.frame(of: 3) == Rect(x: 0, y: 300, width: 1000, height: 300))
    #expect(state.frame(of: 1) == nil)
    try state.run("consume-or-expel right")
    #expect(state.tree() == "s[1 | 2 | 3]")
    try state.run("move left")
    #expect(state.tree() == "s[1 | 3 | 2]")
    try state.run("center-column")
    #expect(state.frame(of: 3) == Rect(x: 250, y: 0, width: 500, height: 600))
  }

  @Test func maximizeColumnFillsTheViewAndGivesTheWidthBack() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2])
    try state.run("maximize-column")
    #expect(state.frame(of: 2) == Rect(x: 0, y: 0, width: 1000, height: 600))
    #expect(state.frame(of: 1) == nil)
    try state.run("maximize-column")
    #expect(state.frame(of: 2)?.width == 500)
  }

  @Test func promoteSwapsWithTheFirstColumnWindow() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    try state.run("promote")
    #expect(state.tree() == "s[3 | 2 | 1]")
    #expect(state.focusedWindow == window(3))
  }

  @Test func commandsOfOtherLayoutsExplainWhyTheyFail() throws {
    var scroll = CoreState.make(config: scrollConfig, windows: [1, 2])
    #expect(
      try scroll.result(of: "orientation horizontal")
        == .failure(.unsupported(command: "orientation", layout: .scroll)))
    #expect(
      try scroll.result(of: "resize height +10")
        == .failure(.unsupported(command: "resize height", layout: .scroll)))
    #expect(
      try scroll.result(of: "join-with left")
        == .failure(.needsLayout(command: "join-with", layout: .tree, current: .scroll)))
    try scroll.run("float on")
    #expect(
      try scroll.result(of: "center-column")
        == .failure(.needsTiledWindow(command: "center-column")))

    var dwindle = CoreState.make(windows: [1])
    #expect(
      try dwindle.result(of: "consume-or-expel left")
        == .failure(.needsLayout(command: "consume-or-expel", layout: .scroll, current: .tree)))
  }

  @Test func switchingLayoutsKeepsTheOrderOfWindows() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("layout scroll")
    #expect(state.tree() == "s[1 | 2 | 3]")
    #expect(state.frame(of: 3) == Rect(x: 500, y: 0, width: 500, height: 600))
    try state.run("layout tree")
    #expect(state.tree() == "h[1 2 3]")
  }

  @Test func draggingAnEdgeSetsTheColumnWidthAndKeepsTheOtherEdge() {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2])
    state.drag(2, to: Rect(x: 400, y: 0, width: 600, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 400, y: 0, width: 600, height: 600))
    #expect(state.frame(of: 1) == Rect(x: -100, y: 0, width: 500, height: 600))
    state.drag(2, to: Rect(x: 400, y: 0, width: 300, height: 500))
    #expect(state.frame(of: 2) == Rect(x: 400, y: 0, width: 300, height: 600))
  }

  @Test func tilesDroppedFromAnotherMonitorBecomeAColumnBesideTheTarget() throws {
    var state = CoreState.make(
      config: scrollConfig, monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(3)))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    state.drag(
      2, to: Rect(x: 1050, y: 0, width: 500, height: 600), droppingAt: Point(x: 1100, y: 300))
    #expect(state.tree("1") == "s[1]")
    #expect(state.tree("2") == "s[2 | 3]")
    #expect(state.focusedWindow == window(2))
    #expect(state.frame(of: 2) == Rect(x: 1000, y: 0, width: 400, height: 600))
    #expect(state.frame(of: 3) == Rect(x: 1400, y: 0, width: 400, height: 600))
  }

  @Test func aTileSwappedInFromAnotherMonitorKeepsTheView() throws {
    var state = CoreState.make(
      config: scrollConfig.with { $0.layout.scroll.columnWidth = 0.3 },
      monitors: [mainMonitor, rightMonitor], windows: [1, 2, 3])
    try state.run("focus-monitor right")
    state.open(4)
    try state.run("focus --window-id 3")
    #expect(state.frame(of: 3) == Rect(x: 600, y: 0, width: 300, height: 600))
    try state.run("swap right")
    #expect(state.tree("1") == "s[1 | 2 | 4]")
    #expect(state.frame(of: 4) == Rect(x: 600, y: 0, width: 300, height: 600))
  }

  @Test func restartsRestoreColumnsWidthsAndTheView() throws {
    var before = CoreState.make(config: scrollConfig, windows: [1, 2, 3, 4])
    try before.run("consume-or-expel left")
    try before.run("column-width 30%")
    try before.run("focus left")
    var after = CoreState.make(config: scrollConfig)
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(.appSnapshot(pid, [1, 2, 3, 4].map { info($0) }))
    #expect(after.restoration == nil)
    #expect(after.workspaces["1"]?.tiling == before.workspaces["1"]?.tiling)
    #expect(after.frames(of: "1") == before.frames(of: "1"))
  }

  @Test func theStatusCountsColumnsAndMarksThoseInViewAndTheFocusedOne() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    #expect(
      state.presentation.status.scroll
        == ScrollStatus(columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2))
    try state.run("focus left")
    try state.run("focus left")
    #expect(
      state.presentation.status.scroll
        == ScrollStatus(columnCount: 3, visibleColumns: 0..<2, focusedColumn: 0))
    try state.run("focus right")
    try state.run("focus right")
    try state.run("consume-or-expel left")
    #expect(
      state.presentation.status.scroll
        == ScrollStatus(columnCount: 2, visibleColumns: 1..<2, focusedColumn: 1))
  }

  @Test func aPartlyVisibleColumnIsInView() {
    let state = CoreState.make(
      config: scrollConfig.with { $0.layout.scroll.columnWidth = 0.6 }, windows: [1, 2])
    #expect(
      state.presentation.status.scroll
        == ScrollStatus(columnCount: 2, visibleColumns: 0..<2, focusedColumn: 1))
  }

  @Test func aFocusedFloatingWindowLeavesNoColumnFocused() throws {
    var state = CoreState.make(config: scrollConfig, windows: [1, 2, 3])
    try state.run("float on")
    #expect(state.presentation.status.scroll?.columnCount == 2)
    #expect(state.presentation.status.scroll?.focusedColumn == nil)
  }

  @Test func onlyAManagedScrollWorkspaceReportsColumns() throws {
    #expect(CoreState.make(windows: [1, 2]).presentation.status.scroll == nil)
    #expect(CoreState.make(config: scrollConfig).presentation.status.scroll == nil)
    var state = CoreState.make(config: scrollConfig, windows: [1, 2])
    try state.run("enable off")
    #expect(state.presentation.status.scroll == nil)
  }
}
