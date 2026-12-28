import Testing

@testable import HitagiCore

struct DragTests {
  @Test func draggingTheTrailingEdgeMovesTheBoundaryWithTheNeighbour() {
    var state = CoreState.make(windows: [1, 2])
    let effects = state.drag(1, to: Rect(x: 0, y: 0, width: 600, height: 600))
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 600, height: 600)),
        window(2): .frame(Rect(x: 600, y: 0, width: 400, height: 600)),
      ])
  }

  @Test func draggingEdgesInMasterStackResizesTheAreasAndTheStack() {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.layout.defaultKind = .masterStack }, windows: [1, 2, 3])
    state.drag(1, to: Rect(x: 0, y: 0, width: 600, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 600, y: 0, width: 400, height: 300))
    state.drag(2, to: Rect(x: 600, y: 0, width: 400, height: 400))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 600, height: 600))
    #expect(state.frame(of: 3) == Rect(x: 600, y: 400, width: 400, height: 200))
  }

  @Test func draggingTheLeadingEdgeGrowsTheWindowTowardsItsNeighbour() {
    var state = CoreState.make(windows: [1, 2])
    state.drag(2, to: Rect(x: 350, y: 0, width: 650, height: 600))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 350, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 350, y: 0, width: 650, height: 600))
  }

  @Test(arguments: [LayoutKind.tree, .bsp, .dwindle])
  func cornerDragsResizeAlongBothAxesInNestedContainers(_ layout: LayoutKind) throws {
    var state = CoreState.make(
      config: gaplessConfig.with { $0.layout.defaultKind = layout }, windows: [1, 2, 3])
    if layout == .tree { try state.run("join-with left") }
    #expect(state.tree() == "h[1 v[2 3]]")
    state.drag(3, to: Rect(x: 400, y: 200, width: 600, height: 400))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 400, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 400, y: 0, width: 600, height: 200))
    #expect(state.frame(of: 3) == Rect(x: 400, y: 200, width: 600, height: 400))
  }

  @Test func edgesWithoutNeighbourSnapBack() {
    var state = CoreState.make(windows: [1, 2])
    let effects = state.drag(1, to: Rect(x: 0, y: 100, width: 500, height: 500))
    #expect(
      placements(in: effects) == [window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600))])
    #expect(state.frame(of: 2) == Rect(x: 500, y: 0, width: 500, height: 600))
  }

  @Test func neighboursKeepAMinimumShare() {
    var state = CoreState.make(windows: [1, 2])
    state.drag(1, to: Rect(x: 0, y: 0, width: 990, height: 600))
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 950, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 950, y: 0, width: 50, height: 600))
  }

  @Test func resizingAFullscreenWindowSnapsBack() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("fullscreen")
    let effects = state.drag(2, to: Rect(x: 200, y: 0, width: 800, height: 600))
    #expect(
      placements(in: effects) == [window(2): .frame(Rect(x: 0, y: 0, width: 1000, height: 600))])
    try state.run("fullscreen")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 500, y: 0, width: 500, height: 600))
  }

  @Test func draggingAnEdgeBesideAFullscreenTileMovesItByTheDraggedDistance() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("fullscreen")
    state.drag(2, to: Rect(x: 333, y: 0, width: 434, height: 600))
    try state.run("fullscreen")
    #expect(state.frame(of: 2) == Rect(x: 333, y: 0, width: 434, height: 600))
    #expect(state.frame(of: 3) == Rect(x: 767, y: 0, width: 233, height: 600))
  }

  @Test func droppingATileOnAnotherSwapsThem() {
    var state = CoreState.make(windows: [1, 2])
    let effects = state.drag(
      1, to: Rect(x: 600, y: 0, width: 500, height: 600), droppingAt: Point(x: 700, y: 10))
    #expect(state.tree() == "h[2 1]")
    #expect(
      placements(in: effects)[window(1)] == .frame(Rect(x: 500, y: 0, width: 500, height: 600)))
  }

  @Test func sizeConstrainedWindowsStillSwapOnDrop() {
    var state = CoreState.make(windows: [1, 2])
    state.send(
      .windowFrameObserved(
        window(1), Rect(x: 0, y: 0, width: 497, height: 600), afterRevision: state.revision))
    state.drag(1, to: Rect(x: 600, y: 0, width: 497, height: 600), droppingAt: Point(x: 700, y: 10))
    #expect(state.tree() == "h[2 1]")
  }

  @Test func dragsAreIgnoredWhilePaused() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("enable off")
    let effects = state.drag(
      1, to: Rect(x: 600, y: 0, width: 400, height: 600), droppingAt: Point(x: 700, y: 10))
    #expect(state.tree() == "h[1 2]")
    #expect(placements(in: effects).isEmpty)
    try state.run("enable on")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 500, y: 0, width: 500, height: 600))
  }

  @Test func tilesDroppedOnAnotherMonitorJoinItsWorkspaceBesideTheTargetTile() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    try state.run("focus-monitor right")
    state.send(.windowCreated(info(3)))
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    let effects = state.drag(
      2, to: Rect(x: 1050, y: 0, width: 500, height: 600), droppingAt: Point(x: 1100, y: 300))
    #expect(state.tree("1") == "h[1]")
    #expect(state.tree("2") == "h[2 3]")
    #expect(state.focusedWindow == window(2))
    #expect(
      placements(in: effects)[window(2)] == .frame(Rect(x: 1000, y: 0, width: 400, height: 600)))
  }

  @Test func tilesDroppedOnAnEmptyMonitorFillIt() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1, 2])
    state.drag(
      2, to: Rect(x: 1200, y: 0, width: 500, height: 600), droppingAt: Point(x: 1300, y: 10))
    #expect(state.tree("1") == "h[1]")
    #expect(state.tree("2") == "h[2]")
    #expect(state.focusedWorkspace == "2")
  }

  @Test func floatingWindowsDroppedOnAnotherMonitorStayThere() throws {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor])
    let dialog = info(1, frame: Rect(x: 100, y: 100, width: 200, height: 100), subrole: "AXDialog")
    state.send(.windowCreated(dialog))
    state.send(.focusObserved(pid, window(1), afterRevision: state.revision))
    state.drag(1, to: Rect(x: 1200, y: 100, width: 200, height: 100))
    #expect(state.windows[window(1)]?.workspace == "2")
    #expect(state.focusedWorkspace == "2")
    try state.run("focus-monitor left")
    #expect(placements(in: try state.run("workspace 7"))[window(1)] == nil)
  }

  @Test func floatingWindowsMovedByTheirAppFollowTheMonitor() {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    let dialog = info(2, frame: Rect(x: 100, y: 100, width: 200, height: 100), subrole: "AXDialog")
    state.send(.windowCreated(dialog))
    state.send(
      .windowFrameObserved(
        window(2), Rect(x: 1200, y: 100, width: 200, height: 100), afterRevision: state.revision))
    #expect(state.windows[window(2)]?.workspace == "2")
    #expect(state.focusedWorkspace == "1")
    #expect(state.focusedWindow == window(1))
  }
}
