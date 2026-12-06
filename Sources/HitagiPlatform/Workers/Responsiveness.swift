struct Responsiveness: Hashable, Sendable {
  private(set) var failedProbes: Int?
  private var hasHeardFromApp = false

  var isResponsive: Bool {
    failedProbes == nil
  }

  var probeDelay: Double? {
    failedProbes.map(Backoff.delay(forAttempt:))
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
