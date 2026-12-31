enum Backoff {
  static let delays: [Double] = [0.5, 1, 2, 4, 8]
  private static let shortestStartingDelay = 0.02
  private static let startingTimeout = 60.0

  static func delay(forAttempt attempt: Int) -> Double {
    delays[min(max(attempt, 0), delays.count - 1)]
  }

  static func delay(afterStartingFor elapsed: Double) -> Double? {
    elapsed < startingTimeout ? max(shortestStartingDelay, elapsed / 10) : nil
  }
}
