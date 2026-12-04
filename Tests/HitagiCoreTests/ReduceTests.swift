import HitagiCore
import Testing

struct ReduceTests {
  let window = WindowID(rawValue: 42)

  @Test func appearedWindowIsTracked() {
    var state = CoreState()
    let effects = reduce(&state, .windowAppeared(window))
    #expect(state.windows == [window])
    #expect(effects.isEmpty)
  }

  @Test func disappearedWindowIsForgotten() {
    var state = CoreState()
    _ = reduce(&state, .windowAppeared(window))
    let effects = reduce(&state, .windowDisappeared(window))
    #expect(state.windows.isEmpty)
    #expect(effects.isEmpty)
  }

  @Test func unknownWindowDisappearingIsIgnored() {
    var state = CoreState()
    _ = reduce(&state, .windowDisappeared(window))
    #expect(state == CoreState())
  }
}
