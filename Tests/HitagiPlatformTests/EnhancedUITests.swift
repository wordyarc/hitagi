import ApplicationServices
import Testing

@testable import HitagiPlatform

struct EnhancedUITests {
  private final class Target: EnhancedUITarget {
    var enabled: Bool? = true
    var readError: AXError?
    var writeError: AXError?
    var reads = 0
    var writes: [Bool] = []

    func readEnhancedUI() throws(AXFailure) -> Bool? {
      reads += 1
      if let readError { throw AXFailure(code: readError) }
      return enabled
    }

    func setEnhancedUI(_ enabled: Bool) throws(AXFailure) {
      writes.append(enabled)
      if let writeError { throw AXFailure(code: writeError) }
      self.enabled = enabled
    }
  }

  private let app = Target()
  private let ms: UInt64 = 1_000_000

  @Test func onlyActualWritesPrepareTheBatch() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    #expect(ui.finishBatch(at: 0) == nil)
    try ui.restore(app)
    #expect(app.reads == 0)
    #expect(app.writes.isEmpty)

    for _ in 0..<10 { try ui.prepare(app, at: 0) }
    #expect(ui.finishBatch(at: ms) == 0)
    try ui.restore(app)
    try ui.restore(app)
    #expect(app.reads == 1)
    #expect(app.writes == [false, true])
    #expect(!ui.needsRestore)
  }

  @Test func offCacheExpiresFromTheOriginalRead() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    app.enabled = false
    for time in [0, 100, 499] {
      try ui.prepare(app, at: UInt64(time) * ms)
      #expect(ui.finishBatch(at: UInt64(time) * ms) == nil)
    }
    try ui.restore(app)
    #expect(app.reads == 1)
    #expect(app.writes.isEmpty)
    app.enabled = true
    try ui.prepare(app, at: 500 * ms)
    #expect(app.reads == 2)
    #expect(ui.finishBatch(at: 500 * ms) == 0)
    #expect(app.writes == [false])
  }

  @Test func aNewWindowInvalidatesBothCaches() throws {
    for unsupported in [false, true] {
      var ui = EnhancedUI(isAssistiveTechnologyActive: false)
      let target = Target()
      target.enabled = false
      target.readError = unsupported ? .attributeUnsupported : nil
      try ui.prepare(target, at: 0)
      #expect(ui.finishBatch(at: 0) == nil)
      target.readError = nil
      target.enabled = true
      let now = (unsupported ? 10_000 : 100) * ms
      try ui.prepare(target, at: now)
      #expect(ui.finishBatch(at: now) == nil)
      #expect(target.reads == 1)
      ui.invalidateCache()
      try ui.prepare(target, at: now)
      #expect(target.reads == 2)
      #expect(target.writes == [false])
    }
  }

  @Test func missingValuesAndReadErrorsAreNotCachedBetweenBatches() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    app.enabled = nil
    try ui.prepare(app, at: 0)
    try ui.prepare(app, at: 0)
    #expect(ui.finishBatch(at: 0) == nil)
    for code in [AXError.failure, .cannotComplete] {
      app.readError = code
      #expect(throws: AXFailure(code: code)) { try ui.prepare(app, at: ms) }
      #expect(ui.finishBatch(at: ms) == nil)
      #expect(!ui.needsRestore)
    }
    app.readError = nil
    app.enabled = true
    try ui.prepare(app, at: 2 * ms)
    #expect(app.reads == 4)
    #expect(app.writes == [false])
  }

  @Test func onlyFastFollowUpsDeferRestorationAndTheDeadlineIsBounded() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    try ui.prepare(app, at: 0)
    #expect(ui.finishBatch(at: 0) == 0)
    try ui.restore(app)
    for time in [50, 150, 250, 350, 450, 500, 550] {
      let now = UInt64(time) * ms
      try ui.prepare(app, at: now)
      #expect(ui.finishBatch(at: now) == min(150 * ms, 550 * ms - now))
      #expect(ui.finishBatch(at: now) == nil)
    }
    try ui.restore(app)
    #expect(app.reads == 2)
    #expect(app.writes == [false, true, false, true])
    try ui.prepare(app, at: 700 * ms)
    #expect(ui.finishBatch(at: 701 * ms) == 0)
  }

  @Test func assistiveTechnologyPreventsSuppressionAndEndsABurst() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: true)
    try ui.prepare(app, at: 0)
    #expect(ui.finishBatch(at: 0) == nil)
    #expect(app.reads == 0)
    ui.isAssistiveTechnologyActive = false
    try ui.prepare(app, at: ms)
    #expect(ui.finishBatch(at: ms) == 0)
    try ui.restore(app)
    try ui.prepare(app, at: 2 * ms)
    #expect(ui.finishBatch(at: 2 * ms) == 150 * ms)
    ui.isAssistiveTechnologyActive = true
    #expect(ui.needsRestore)
    try ui.restore(app)
    try ui.prepare(app, at: 3 * ms)
    #expect(ui.finishBatch(at: 3 * ms) == nil)
    #expect(app.reads == 2)
    #expect(app.writes == [false, true, false, true])
  }

  @Test func aSlowBatchConsumesTheDeferralBudget() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    try ui.prepare(app, at: 0)
    #expect(ui.finishBatch(at: 0) == 0)
    try ui.restore(app)
    try ui.prepare(app, at: 10 * ms)
    #expect(ui.finishBatch(at: 620 * ms) == 0)
    ui.invalidateCache()
    #expect(ui.shouldRetryRestore)
    try ui.restore(app)
    #expect(app.enabled == true)
    #expect(!ui.needsRestore)
  }

  @Test func onlyAnAmbiguousDisableFailureRequiresRestoration() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    app.writeError = .failure
    #expect(throws: AXFailure(code: .failure)) { try ui.prepare(app, at: 0) }
    #expect(ui.finishBatch(at: 0) == nil)
    #expect(!ui.needsRestore)
    app.writeError = .cannotComplete
    #expect(throws: AXFailure(code: .cannotComplete)) { try ui.prepare(app, at: ms) }
    #expect(ui.finishBatch(at: ms) == nil)
    #expect(ui.shouldRetryRestore)
    app.writeError = nil
    try ui.restore(app)
    #expect(app.writes == [false, false, true])
  }

  @Test func failedRestoreSurvivesCacheInvalidationAndRetriesOnceBeforeWaitingForWork() throws {
    var ui = EnhancedUI(isAssistiveTechnologyActive: false)
    try ui.prepare(app, at: 0)
    #expect(ui.finishBatch(at: ms) == 0)
    #expect(ui.shouldRetryRestore)
    app.writeError = .cannotComplete
    #expect(throws: AXFailure(code: .cannotComplete)) { try ui.restore(app) }
    ui.invalidateCache()
    #expect(ui.shouldRetryRestore)
    try ui.prepare(app, at: 2 * ms)
    #expect(ui.finishBatch(at: 2 * ms) == nil)
    #expect(throws: AXFailure(code: .cannotComplete)) { try ui.restore(app) }
    #expect(!ui.shouldRetryRestore)
    #expect(ui.needsRestore)
    try ui.prepare(app, at: 3 * ms)
    #expect(ui.finishBatch(at: 3 * ms) == 0)
    app.writeError = nil
    try ui.restore(app)
    #expect(app.reads == 1)
    #expect(app.writes == [false, true, true, true])
    #expect(!ui.needsRestore)
  }
}
