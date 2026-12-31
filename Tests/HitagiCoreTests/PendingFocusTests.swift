import Testing

@testable import HitagiCore

struct PendingFocusTests {
  let onWindow1 = Point(x: 100, y: 300)
  let onWindow2 = Point(x: 900, y: 300)

  func focusRequests(_ effects: [Effect]) -> [WindowID] {
    effects.compactMap { if case .app(_, .focus(let id, _)) = $0 { id } else { nil } }
  }

  func stateFocusingWindow2() throws -> CoreState {
    var state = CoreState.make(windows: [2, 1])
    try state.run("move left")
    #expect(focusRequests(try state.run("focus right")) == [window(2)])
    return state
  }

  func press(at location: Point, in state: inout CoreState) -> [Effect] {
    state.send(.mouseButtonChanged(isPressed: true, location: location))
  }

  @Test func aClickOnAnotherWindowReplacesAnUnansweredRequest() throws {
    var state = try stateFocusingWindow2()
    let requested = state.revision
    let effects = press(at: onWindow1, in: &state)
    #expect(effects == [.app(pid, .focus(window(1), state.revision))])
    #expect(state.revision > requested)
    state.send(.focusObserved(pid, window(2), afterRevision: requested))
    #expect(state.focusedWindow == window(1))
    #expect(state.send(.focusObserved(pid, window(1), afterRevision: state.revision)).isEmpty)
    #expect(state.focusedWindow == window(1))
  }

  @Test func aClickInTheSameBatchReplacesTheRequest() throws {
    var state = CoreState.make(windows: [2, 1])
    try state.run("move left")
    let effects = reduce(
      &state,
      [
        .command(CommandRequest(commands: try Command.parse("focus right"))),
        .mouseButtonChanged(isPressed: true, location: onWindow1),
      ])
    #expect(focusRequests(effects) == [window(1)])
  }

  @Test func aClickOnTheRequestedWindowKeepsTheRequest() throws {
    var state = try stateFocusingWindow2()
    #expect(press(at: onWindow2, in: &state).isEmpty)
    #expect(state.focusedWindow == window(2))
  }

  @Test func aClickAfterTheAnswerIsLeftToTheApp() throws {
    var state = try stateFocusingWindow2()
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    #expect(press(at: onWindow1, in: &state).isEmpty)
  }

  @Test func aStaleObservationDoesNotAnswerTheRequest() throws {
    var state = CoreState.make(windows: [2, 1])
    try state.run("move left")
    let stale = state.revision
    try state.run("focus right")
    state.send(.focusObserved(pid, window(1), afterRevision: stale))
    #expect(focusRequests(press(at: onWindow1, in: &state)) == [window(1)])
  }

  @Test func aClickWhereWindowsOverlapKeepsTheRequest() throws {
    var state = CoreState.make(windows: [3, 2, 1])
    state.send(.focusObserved(pid, window(3), afterRevision: state.revision))
    try state.run("float toggle")
    try state.run("focus tiling")
    let floating = try #require(state.frame(of: 3))
    #expect(state.ledger.focus.isAwaitingAnswer)
    #expect(press(at: floating.center, in: &state).isEmpty)
  }

  @Test func aClickOutsideTheLayoutKeepsTheRequest() throws {
    var state = try stateFocusingWindow2()
    #expect(press(at: Point(x: 5000, y: 5000), in: &state).isEmpty)
    #expect(state.focusedWindow == window(2))
  }

  @Test func anAppThatHungDuringTheRequestIsAskedAgain() throws {
    var state = try stateFocusingWindow2()
    #expect(state.send(.appResponsivenessChanged(pid, isResponsive: false)).isEmpty)
    let effects = state.send(.appResponsivenessChanged(pid, isResponsive: true))
    #expect(effects == [.app(pid, .focus(window(2), state.revision))])
  }

  @Test func anAnsweredRequestIsNotRepeatedAfterAHang() throws {
    var state = try stateFocusingWindow2()
    state.send(.focusObserved(pid, window(2), afterRevision: state.revision))
    state.send(.appResponsivenessChanged(pid, isResponsive: false))
    #expect(state.send(.appResponsivenessChanged(pid, isResponsive: true)).isEmpty)
  }

  @Test func leavingAHungAppCancelsItsRequest() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    #expect(focusRequests(try state.run("workspace 2")) == [window(2)])
    state.send(.appResponsivenessChanged(otherPID, isResponsive: false))
    #expect(focusRequests(try state.run("workspace 1")) == [window(1)])
    #expect(state.send(.appResponsivenessChanged(otherPID, isResponsive: true)).isEmpty)
    #expect(state.focusedWindow == window(1))
  }

  @Test func aClickWhileMonitorsChangeKeepsTheRequest() throws {
    var state = try stateFocusingWindow2()
    state.send(.monitorsChanging)
    #expect(press(at: onWindow1, in: &state).isEmpty)
  }
}
