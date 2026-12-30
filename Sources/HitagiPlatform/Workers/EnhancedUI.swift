import ApplicationServices

protocol EnhancedUITarget {
  func readEnhancedUI() throws(AXFailure) -> Bool?
  func setEnhancedUI(_ enabled: Bool) throws(AXFailure)
}

struct EnhancedUI {
  private enum State {
    case unknown
    case unsupported
    case off(until: UInt64)
    case disabled(until: UInt64)
    case awaitingRetry
    case retryFailed
  }

  private static let cacheLifetime: UInt64 = 500_000_000
  private static let burstInterval: UInt64 = 150_000_000
  private static let maximumDeferral: UInt64 = 500_000_000

  private var state = State.unknown
  private var prepared = false
  private var lastBatch: UInt64?
  var isAssistiveTechnologyActive: Bool {
    didSet { invalidateCache() }
  }

  init(isAssistiveTechnologyActive: Bool) {
    self.isAssistiveTechnologyActive = isAssistiveTechnologyActive
  }

  var needsRestore: Bool {
    switch state {
    case .disabled, .awaitingRetry, .retryFailed: true
    default: false
    }
  }

  var shouldRetryRestore: Bool {
    if case .retryFailed = state { return false }
    return needsRestore
  }

  mutating func invalidateCache() {
    if !needsRestore { state = .unknown }
    lastBatch = nil
  }

  mutating func prepare(_ target: some EnhancedUITarget, at now: UInt64) throws(AXFailure) {
    guard !prepared else { return }
    prepared = true
    guard !isAssistiveTechnologyActive else { return }
    switch state {
    case .unsupported, .disabled, .awaitingRetry, .retryFailed: return
    case .off(let until) where now < until: return
    default: state = .unknown
    }

    let enabled: Bool?
    do {
      enabled = try target.readEnhancedUI()
    } catch  where error.code == .attributeUnsupported {
      state = .unsupported
      return
    }
    guard let enabled else { return }
    guard enabled else {
      state = .off(until: now + Self.cacheLifetime)
      return
    }
    do {
      try target.setEnhancedUI(false)
    } catch {
      if error.isTimeout { state = .awaitingRetry }
      throw error
    }
    let repeated = lastBatch.map { now < $0 + Self.burstInterval } ?? false
    state = .disabled(until: repeated ? now + Self.maximumDeferral : now)
  }

  mutating func finishBatch(at now: UInt64) -> UInt64? {
    guard prepared else { return nil }
    prepared = false
    switch state {
    case .disabled(let until):
      lastBatch = now
      return until > now ? min(until - now, Self.burstInterval) : 0
    case .retryFailed: return 0
    default: return nil
    }
  }

  mutating func restore(_ target: some EnhancedUITarget) throws(AXFailure) {
    guard needsRestore else { return }
    if case .awaitingRetry = state {
      state = .retryFailed
    } else {
      state = .awaitingRetry
    }
    try target.setEnhancedUI(true)
    state = .unknown
  }
}
