struct Responsiveness: Hashable, Sendable {
  private enum State: Hashable, Sendable {
    case responsive
    case unresponsive(failedProbes: Int, hasHeardFromApp: Bool)
  }

  private static let quickProbeCount = 16
  private static let quickProbeDelay = 0.02

  private var state = State.responsive

  var isResponsive: Bool {
    state == .responsive
  }

  var probeDelay: Double? {
    guard case .unresponsive(let failedProbes, _) = state else { return nil }
    guard !probesQuickly else { return Self.quickProbeDelay }
    return Backoff.delay(forAttempt: failedProbes - Self.quickProbeCount)
  }

  var probesQuickly: Bool {
    guard case .unresponsive(let failedProbes, _) = state else { return false }
    return failedProbes < Self.quickProbeCount
  }

  mutating func noteTimeout() -> Bool {
    guard isResponsive else { return false }
    state = .unresponsive(failedProbes: 0, hasHeardFromApp: false)
    return true
  }

  mutating func noteProbeTimedOut() {
    guard case .unresponsive(let failedProbes, let hasHeardFromApp) = state else { return }
    state = .unresponsive(failedProbes: failedProbes + 1, hasHeardFromApp: hasHeardFromApp)
  }

  mutating func noteResponded() {
    state = .responsive
  }

  mutating func noteNotification() {
    guard case .unresponsive(let failedProbes, _) = state else { return }
    state = .unresponsive(failedProbes: failedProbes, hasHeardFromApp: true)
  }

  mutating func takeNotificationWhileUnresponsive() -> Bool {
    guard case .unresponsive(let failedProbes, true) = state else { return false }
    state = .unresponsive(failedProbes: failedProbes, hasHeardFromApp: false)
    return true
  }
}
