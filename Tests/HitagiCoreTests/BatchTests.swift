import Testing

@testable import HitagiCore

struct BatchReduceTests {
  @Test func anActivationBatchedBeforeTheHideThatCausedItIsIgnored() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let activation = state.revision
    let effects = reduce(
      &state,
      [
        .focusObserved(otherPID, window(2), afterRevision: activation),
        .appHiddenChanged(pid, isHidden: true),
      ])
    #expect(effects.contains { if case .releaseFocus = $0 { true } else { false } })
    #expect(state.focusedWorkspace == "1")
  }

  @Test func anActivationBatchedBeforeTheQuitThatCausedItIsIgnored() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    let activation = state.revision
    _ = reduce(
      &state,
      [.focusObserved(otherPID, window(2), afterRevision: activation), .appTerminated(pid)])
    #expect(state.focusedWorkspace == "1")
  }

  @Test func anActivationBatchedAfterTheHideStillSwitches() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    var hidden = state
    hidden.send(.appHiddenChanged(pid, isHidden: true))
    _ = reduce(
      &state,
      [
        .appHiddenChanged(pid, isHidden: true),
        .focusObserved(otherPID, window(2), afterRevision: hidden.revision),
      ])
    #expect(state.focusedWorkspace == "2")
  }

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
    #expect(effects.contains { if case .app(_, .focus(window(1), _)) = $0 { true } else { false } })
  }

  @Test func windowsGoneByTheEndOfABatchAreNotPlaced() {
    var state = CoreState.make(windows: [1])
    let effects = reduce(
      &state,
      [
        .windowCreated(info(2)),
        .windowFrameObserved(
          window(1), Rect(x: 0, y: 0, width: 500, height: 600), afterRevision: state.revision),
        .windowDestroyed(window(2)),
      ])
    #expect(placements(in: effects)[window(2)] == nil)
  }

  @Test func aBatchPlacesEachWindowOnceWhereItEnds() throws {
    var state = CoreState.make(windows: [1, 2])
    var batched = state
    let events: [Event] = [
      .windowCreated(info(3)), .windowCreated(info(4)),
      .command(CommandRequest(commands: try Command.parse("workspace 2"))),
      .windowCreated(info(5)), .windowMinimizedChanged(window(1), isMinimized: true),
    ]
    var screen: [WindowID: Placement] = [:]
    for event in events {
      screen.merge(placements(in: state.send(event))) { $1 }
    }
    let effects = reduce(&batched, events)
    let placed = placements(in: effects)
    #expect(effects.count { if case .app(_, .place) = $0 { true } else { false } } == placed.count)
    #expect(placed[window(1)] == nil)
    #expect(placed.count == 4)
    for (id, placement) in placed {
      #expect(screen[id] == placement)
    }
    #expect(batched.workspaces == state.workspaces)
    #expect(batched.focusedWindow == state.focusedWindow)
  }

  @Test(arguments: LayoutKind.allCases, 1...6)
  func aBatchWithoutDeparturesEndsWhereSteppingThroughItEnds(layout: LayoutKind, seed: UInt64)
    throws
  {
    var fuzzer = SessionFuzzer(seed: seed &* 7919, mix: .withoutDepartures)
    var batched = CoreState.make(
      config: SessionFuzzer.config(layout, seed: seed), monitors: [mainMonitor, rightMonitor])
    for round in 0..<80 {
      let batch = try fuzzer.batch(after: batched)
      var sequential = batched
      for event in batch {
        sequential.send(event)
      }
      fuzzer.note(reduce(&batched, batch))
      let comment = Comment(rawValue: "seed \(seed), round \(round), batch \(batch)")
      #expect(
        batched.windows.mapValues(\.workspace) == sequential.windows.mapValues(\.workspace),
        comment)
      #expect(batched.windows.mapValues(\.kind) == sequential.windows.mapValues(\.kind), comment)
      #expect(batched.visibleWorkspaces == sequential.visibleWorkspaces, comment)
      #expect(batched.focusedWorkspace == sequential.focusedWorkspace, comment)
      #expect(batched.focusedWindow == sequential.focusedWindow, comment)
      #expect(framesOnScreen(batched) == framesOnScreen(sequential), comment)
    }
  }

  @Test(arguments: LayoutKind.allCases, 1...6)
  func randomBatchesKeepInvariants(layout: LayoutKind, seed: UInt64) throws {
    var fuzzer = SessionFuzzer(seed: seed &* 7919)
    var state = CoreState.make(
      config: SessionFuzzer.config(layout, seed: seed), monitors: [mainMonitor, rightMonitor])
    for round in 0..<80 {
      let context = "seed \(seed), round \(round)"
      #expect(
        state.ledger.focus.accepts(observedAfter: fuzzer.appliedFocus),
        "the last focus the platform applied is stale: \(context)")
      let batch = try fuzzer.batch(after: state)
      let effects = reduce(&state, batch)
      fuzzer.note(effects)
      checkInvariants(state, effects: effects, context: "\(context), batch \(batch)")
      let echo = state.send(.windowTitleChanged(WindowID(rawValue: .max), ""))
      #expect(echo.isEmpty, "diff isn't stable: \(context)")
    }
  }

  private func framesOnScreen(_ state: CoreState) -> [WindowID: Rect] {
    guard state.readiness.canManageWindows, !state.monitors.isEmpty else { return [:] }
    var frames: [WindowID: Rect] = [:]
    for id in state.windows.keys where state.isLaidOut(id) {
      if case .frame(let frame)? = state.ledger.placement(of: id) {
        frames[id] = frame
      }
    }
    return frames
  }
}
