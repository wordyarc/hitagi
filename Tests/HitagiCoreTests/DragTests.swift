import Testing

@testable import HitagiCore

struct DragTests {
  @discardableResult
  func drag(
    _ raw: UInt32, to frame: Rect, droppingAt location: Point? = nil, in state: inout CoreState
  ) -> [Effect] {
    state.send(.mouseButtonChanged(isPressed: true, location: frame.center))
    state.send(.windowFrameObserved(window(raw), frame, afterRevision: state.revision))
    return state.send(.mouseButtonChanged(isPressed: false, location: location ?? frame.center))
  }

  @Test func draggingTheTrailingEdgeMovesTheBoundaryWithTheNeighbour() {
    var state = CoreState.make(windows: [1, 2])
    let effects = drag(1, to: Rect(x: 0, y: 0, width: 600, height: 600), in: &state)
    #expect(
      placements(in: effects) == [
        window(1): .frame(Rect(x: 0, y: 0, width: 600, height: 600)),
        window(2): .frame(Rect(x: 600, y: 0, width: 400, height: 600)),
      ])
  }

  @Test func draggingTheLeadingEdgeGrowsTheWindowTowardsItsNeighbour() {
    var state = CoreState.make(windows: [1, 2])
    drag(2, to: Rect(x: 350, y: 0, width: 650, height: 600), in: &state)
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 350, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 350, y: 0, width: 650, height: 600))
  }

  @Test func cornerDragsResizeAlongBothAxesInNestedContainers() throws {
    var state = CoreState.make(windows: [1, 2, 3])
    try state.run("join-with left")
    #expect(state.tree() == "h[1 v[2 3]]")
    drag(3, to: Rect(x: 400, y: 200, width: 600, height: 400), in: &state)
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 400, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 400, y: 0, width: 600, height: 200))
    #expect(state.frame(of: 3) == Rect(x: 400, y: 200, width: 600, height: 400))
  }

  @Test func edgesWithoutNeighbourSnapBack() {
    var state = CoreState.make(windows: [1, 2])
    let effects = drag(1, to: Rect(x: 0, y: 100, width: 500, height: 500), in: &state)
    #expect(
      placements(in: effects) == [window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600))])
    #expect(state.workspaces["1"]?.root.children.map(\.weight) == [1, 1])
  }

  @Test func neighboursKeepAMinimumShare() {
    var state = CoreState.make(windows: [1, 2])
    drag(1, to: Rect(x: 0, y: 0, width: 990, height: 600), in: &state)
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 950, height: 600))
    #expect(state.frame(of: 2) == Rect(x: 950, y: 0, width: 50, height: 600))
  }

  @Test func resizingAFullscreenWindowSnapsBack() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("fullscreen")
    let effects = drag(2, to: Rect(x: 0, y: 0, width: 800, height: 600), in: &state)
    #expect(
      placements(in: effects) == [window(2): .frame(Rect(x: 0, y: 0, width: 1000, height: 600))])
    #expect(state.workspaces["1"]?.root.children.map(\.weight) == [1, 1])
  }

  @Test func sizeConstrainedWindowsStillSwapOnDrop() {
    var state = CoreState.make(windows: [1, 2])
    state.send(
      .windowFrameObserved(
        window(1), Rect(x: 0, y: 0, width: 497, height: 600), afterRevision: state.revision))
    drag(
      1, to: Rect(x: 600, y: 0, width: 497, height: 600), droppingAt: Point(x: 700, y: 10),
      in: &state)
    #expect(state.tree() == "h[2 1]")
  }

  @Test func dragsAreIgnoredWhilePaused() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("enable off")
    let effects = drag(
      1, to: Rect(x: 600, y: 0, width: 400, height: 600), droppingAt: Point(x: 700, y: 10),
      in: &state)
    #expect(state.tree() == "h[1 2]")
    #expect(placements(in: effects).isEmpty)
    #expect(state.workspaces["1"]?.root.children.map(\.weight) == [1, 1])
  }
}
