import Testing

@testable import HitagiCore

struct StrayWindowTests {
  private let elsewhere = Rect(x: 200, y: 90, width: 500, height: 400)

  private func stray(_ raw: UInt32, in state: inout CoreState, after revision: Revision? = nil)
    -> [WindowID: Placement]
  {
    let revision = revision ?? state.revision
    state.send(.windowFrameObserved(window(raw), elsewhere, afterRevision: revision))
    return placements(in: state.send(.windowStrayed(window(raw), afterRevision: revision)))
  }

  @Test func tilesReturnToTheirPlace() {
    var state = CoreState.make(windows: [1, 2])
    let returned = stray(1, in: &state)
    #expect(returned == [window(1): .frame(Rect(x: 0, y: 0, width: 500, height: 600))])
    #expect(state.windows[window(1)]?.frame == Rect(x: 0, y: 0, width: 500, height: 600))
  }

  @Test func hiddenWindowsAreHiddenAgain() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let returned = stray(2, in: &state)
    #expect(returned == [window(2): .hidden(Point(x: 999, y: 599))])
    #expect(state.focusedWorkspace == "1")
  }

  @Test func floatingWindowsStayWhereTheyAre() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("float on")
    #expect(stray(2, in: &state).isEmpty)
    #expect(state.windows[window(2)]?.floatingFrame == elsewhere)
  }

  @Test func fullscreenFloatingWindowsReturn() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("float on")
    try state.run("fullscreen")
    #expect(
      stray(2, in: &state) == [window(2): .frame(Rect(x: 0, y: 0, width: 1000, height: 600))])
  }

  @Test func strayingBeforeTheLatestPlacementIsIgnored() {
    var state = CoreState.make(windows: [1])
    let before = state.revision
    state.open(2)
    #expect(stray(1, in: &state, after: before).isEmpty)
  }

  @Test func draggedWindowsAreNotReturned() {
    var state = CoreState.make(windows: [1, 2])
    state.send(.mouseButtonChanged(isPressed: true, location: Point(x: 100, y: 10)))
    #expect(stray(1, in: &state).isEmpty)
  }

  @Test(arguments: [
    Event.sessionChanged(isActive: false), .accessibilityChanged(isGranted: false),
    .command(CommandRequest(commands: [.enable(.off)])),
  ])
  func nothingReturnsWhileWindowsAreNotManaged(_ event: Event) {
    var state = CoreState.make(windows: [1, 2])
    state.send(event)
    #expect(stray(1, in: &state).isEmpty)
  }
}
