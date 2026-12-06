struct Responsiveness: Hashable, Sendable {
  static let retryDelays: [Double] = [0.5, 1, 2, 4, 8]

  private(set) var failedProbes: Int?
  private var hasHeardFromApp = false

  var isResponsive: Bool {
    failedProbes == nil
  }

  var probeDelay: Double? {
    failedProbes.map(Self.delay(forAttempt:))
  }

  static func delay(forAttempt attempt: Int) -> Double {
    retryDelays[min(max(attempt, 0), retryDelays.count - 1)]
  }

  mutating func noteTimeout() -> Bool {
    guard isResponsive else { return false }
    failedProbes = 0
    return true
  }

  mutating func noteProbeTimedOut() {
    failedProbes = failedProbes.map { $0 + 1 }
  }

  mutating func noteResponded() {
    failedProbes = nil
    hasHeardFromApp = false
  }

  mutating func noteNotification() {
    if !isResponsive {
      hasHeardFromApp = true
    }
  }

  mutating func takeNotificationWhileUnresponsive() -> Bool {
    defer { hasHeardFromApp = false }
    return hasHeardFromApp
  }
}
