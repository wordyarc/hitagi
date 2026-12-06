import Testing

@testable import HitagiConfig
@testable import HitagiCore

struct BatchOrderTests {
  let first = ProcessID(rawValue: 1)
  let second = ProcessID(rawValue: 2)

  func focus(_ pid: ProcessID) -> Event {
    .focusObserved(pid, WindowID(rawValue: 9), afterRevision: .initial)
  }

  @Test func focusObservedBeforeADepartureWaitsForIt() {
    let events: [Event] = [
      focus(second), .windowDestroyed(window(5)), .appHiddenChanged(first, isHidden: true),
      .appTerminated(first), focus(first),
    ]
    #expect(
      describe(Event.deferringFocusObservations(events)) == [
        "destroyed", "hidden", "terminated", "focus 2", "focus 1",
      ])
  }

  @Test func batchesWithoutDeparturesKeepTheirOrder() {
    let events: [Event] = [
      focus(second), .appHiddenChanged(first, isHidden: false), focus(first),
    ]
    #expect(
      describe(Event.deferringFocusObservations(events)) == ["focus 2", "shown", "focus 1"])
  }

  func describe(_ events: [Event]) -> [String] {
    events.map { event in
      switch event {
      case .windowDestroyed: "destroyed"
      case .focusObserved(let pid, _, _): "focus \(pid.rawValue)"
      case .appHiddenChanged(_, let isHidden): isHidden ? "hidden" : "shown"
      case .appTerminated: "terminated"
      default: "event"
      }
    }
  }
}

struct BatchReduceTests {
  @Test func staleFloatingObservationAfterACommandInTheSameBatchIsIgnored() throws {
    var state = CoreState.make(windows: [1, 2])
    let tile = try #require(state.frame(of: 2))
    let observedAt = state.revision
    let effects = reduce(
      &state,
      [
        .command(CommandRequest(commands: try Command.parse("float on"))),
        .windowFrameObserved(window(2), tile, afterRevision: observedAt),
      ])
    let floating = Rect(x: 600, y: 200, width: 300, height: 200)
    #expect(state.windows[window(2)]?.floatingFrame == floating)
    #expect(placements(in: effects)[window(2)] == .frame(floating))
  }

  @Test func staleFocusObservationAfterACommandInTheSameBatchIsIgnored() throws {
    var state = CoreState.make(windows: [1, 2])
    let observedAt = state.revision
    let effects = reduce(
      &state,
      [
        .command(CommandRequest(commands: try Command.parse("focus left"))),
        .focusObserved(pid, window(2), afterRevision: observedAt),
      ])
    #expect(state.focusedWindow == window(1))
    #expect(effects.contains { if case .focus(window(1), _, _) = $0 { true } else { false } })
  }

  @Test func aBatchPlacesEachWindowOnceWhereItEnds() throws {
    var state = CoreState.make(windows: [1, 2])
    var batched = state
    let events: [Event] = [
      .windowCreated(info(3)), .windowCreated(info(4)),
      .command(CommandRequest(commands: try Command.parse("workspace 2"))),
      .windowCreated(info(5)), .windowMinimizedChanged(window(1), isMinimized: true),
    ]
    for event in events {
      state.send(event)
    }
    let placed = placements(in: reduce(&batched, events))
    #expect(placed[window(1)] == nil)
    #expect(placed.count == 4)
    for (id, placement) in placed {
      #expect(state.windows[id]?.request.placement == placement)
    }
    #expect(batched.workspaces == state.workspaces)
    #expect(batched.focusedWindow == state.focusedWindow)
  }

  @Test(arguments: LayoutKind.allCases, 1...6)
  func randomBatchesKeepInvariants(layout: LayoutKind, seed: UInt64) throws {
    var generator = SeededGenerator(state: seed &* 7919)
    var state = CoreState.make(
      config: Config.default.with {
        $0.innerGap = 6
        $0.outerGaps = Insets(all: 10)
        $0.layout.defaultKind = layout
      },
      monitors: [mainMonitor, rightMonitor])
    var nextWindow: UInt32 = 1
    for round in 0..<80 {
      var scratch = state
      var batch: [Event] = []
      for _ in 0..<Int.random(in: 1...6, using: &generator) {
        let step = try randomStep(in: scratch, nextWindow: &nextWindow, using: &generator)
        for event in step {
          scratch.send(event)
        }
        batch += step
      }
      let effects = reduce(&state, batch)
      let context = "seed \(seed), round \(round), batch \(batch)"
      InvariantTests().check(state, effects: effects, context: context)
      let echo = state.send(.windowTitleChanged(WindowID(rawValue: .max), ""))
      #expect(echo.isEmpty, "diff isn't stable: \(context)")
    }
  }

  private func randomStep(
    in state: CoreState, nextWindow: inout UInt32, using generator: inout SeededGenerator
  ) throws -> [Event] {
    let known = state.windows.keys.sorted()
    switch Int.random(in: 0..<12, using: &generator) {
    case 0..<3:
      defer { nextWindow += 1 }
      return [.windowCreated(info(nextWindow))]
    case 3 where !known.isEmpty:
      return [.windowDestroyed(known.randomElement(using: &generator)!)]
    case 4 where !known.isEmpty:
      return [
        .focusObserved(pid, known.randomElement(using: &generator)!, afterRevision: state.revision)
      ]
    case 5 where !known.isEmpty:
      let id = known.randomElement(using: &generator)!
      let frame = state.windows[id]!.frame
      let dragged = Rect(
        x: frame.x + 40, y: frame.y + 30, width: frame.width, height: frame.height)
      return [
        .mouseButtonChanged(isPressed: true, location: frame.center),
        .windowFrameObserved(id, dragged, afterRevision: state.revision.next()),
        .mouseButtonChanged(isPressed: false, location: dragged.center),
      ]
    case 6:
      return [.appHiddenChanged(pid, isHidden: state.apps[pid]?.isHidden == false)]
    case 7:
      return [
        .monitorsChanged(
          [mainMonitor, rightMonitor].prefix(.random(in: 1...2, using: &generator)).map { $0 })
      ]
    default:
      let text = InvariantTests.commands.randomElement(using: &generator)!
      return [.command(CommandRequest(commands: try Command.parse(text)))]
    }
  }
}
