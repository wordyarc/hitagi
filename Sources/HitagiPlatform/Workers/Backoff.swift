enum Backoff {
  static let delays: [Double] = [0.5, 1, 2, 4, 8]

  static func delay(forAttempt attempt: Int) -> Double {
    delays[min(max(attempt, 0), delays.count - 1)]
  }
}
