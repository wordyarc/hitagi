import Testing

@testable import HitagiCore

struct InvariantTests {
  @Test(arguments: LayoutKind.allCases, 1...12)
  func randomSessionsKeepInvariants(layout: LayoutKind, seed: UInt64) throws {
    var fuzzer = SessionFuzzer(seed: seed)
    var state = CoreState.make(
      config: SessionFuzzer.config(layout, seed: seed),
      monitors: SessionFuzzer.topologies[Int(seed % 2)])
    for step in 0..<300 {
      let context = "seed \(seed), step \(step)"
      #expect(
        state.ledger.focus.accepts(observedAfter: fuzzer.appliedFocus),
        "the last focus the platform applied is stale: \(context)")
      for event in try fuzzer.events(for: state) {
        let effects = state.send(event)
        fuzzer.note(effects)
        checkInvariants(state, effects: effects, context: "\(context), event \(event)")
      }
      let echo = state.send(.windowTitleChanged(WindowID(rawValue: .max), ""))
      #expect(echo.isEmpty, "diff isn't stable: \(context)")
    }
  }
}
