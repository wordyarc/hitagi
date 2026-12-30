import Synchronization

enum LatencyStage: String, CaseIterable, Sendable {
  case hotkey
  case model
  case reduce
  case route
  case submit
  case present
  case queue
  case apply
  case total
  case tap
  case carbon
  case recover
  case expired
  case dropped
}

struct LatencyTrace: Hashable, Sendable {
  let id: UInt64
  let start: UInt64

  fileprivate func hasExpired(at now: UInt64) -> Bool {
    now - min(start, now) >= LatencyLog.traceLifetime
  }
}

struct LatencySummary: Hashable, Sendable {
  let stage: LatencyStage
  let count: Int
  var p50: UInt64?
  var p95: UInt64?
  var p99: UInt64?
  var max: UInt64?
}

struct LatencyBuffer<Element: Sendable>: Sendable {
  let capacity: Int
  private(set) var count = 0
  private(set) var values: [Element] = []

  init(capacity: Int) {
    precondition(capacity > 0)
    self.capacity = capacity
  }

  @discardableResult
  mutating func record(_ value: Element) -> Element? {
    defer { count += 1 }
    if values.count < capacity {
      values.append(value)
      return nil
    }
    let next = count % capacity
    let evicted = values[next]
    values[next] = value
    return evicted
  }
}

typealias LatencySamples = LatencyBuffer<UInt64>

extension LatencyBuffer where Element == UInt64 {
  func summary(of stage: LatencyStage) -> LatencySummary? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    func percentile(_ fraction: Double) -> UInt64 {
      sorted[Swift.max(0, Int((fraction * Double(sorted.count)).rounded(.up)) - 1)]
    }
    return LatencySummary(
      stage: stage, count: count, p50: percentile(0.5), p95: percentile(0.95),
      p99: percentile(0.99), max: sorted[sorted.count - 1])
  }
}

struct LatencyLog: Sendable {
  static let sampleCapacity = 4096
  static let traceLifetime: UInt64 = 10_000_000_000

  private var samples: [LatencyStage: LatencySamples] = [:]
  private var recent = LatencyBuffer<LatencyTrace>(capacity: sampleCapacity)
  private var pending: [LatencyTrace: Int] = [:]
  private var expired = 0
  private var dropped = 0

  func summaries(at now: UInt64) -> [LatencySummary] {
    var result = LatencyStage.allCases.compactMap { samples[$0]?.summary(of: $0) }
    let timedOut = expired + pending.keys.count { $0.hasExpired(at: now) }
    if timedOut > 0 { result.append(LatencySummary(stage: .expired, count: timedOut)) }
    if dropped > 0 { result.append(LatencySummary(stage: .dropped, count: dropped)) }
    return result
  }

  mutating func record(_ stage: LatencyStage, _ duration: UInt64) {
    samples[stage, default: LatencySamples(capacity: Self.sampleCapacity)].record(duration)
  }

  mutating func begin(_ trace: LatencyTrace, workers: Int, at now: UInt64) {
    if let oldest = recent.record(trace) {
      cancel(oldest, at: now)
    }
    pending[trace] = workers
  }

  mutating func cancel(_ trace: LatencyTrace, at now: UInt64) {
    guard pending.removeValue(forKey: trace) != nil else { return }
    if trace.hasExpired(at: now) {
      expired += 1
    } else {
      dropped += 1
    }
  }

  mutating func finish(_ traces: [LatencyTrace], at now: UInt64) {
    for trace in traces {
      guard let remaining = pending[trace] else { continue }
      if trace.hasExpired(at: now) {
        cancel(trace, at: now)
      } else if remaining > 1 {
        pending[trace] = remaining - 1
      } else {
        pending[trace] = nil
        record(.total, now - min(trace.start, now))
      }
    }
  }
}

final class LatencyRecorder: Sendable {
  private let log = Mutex(LatencyLog())

  func record(_ press: KeyPress) {
    let now = uptimeNanoseconds()
    log.withLock {
      $0.record(.hotkey, press.delay)
      $0.record(press.source == .tap ? .tap : .carbon, press.delay)
      $0.record(.model, now - min(now, press.received))
    }
  }

  func record(_ stage: LatencyStage, _ duration: UInt64) {
    log.withLock { $0.record(stage, duration) }
  }

  func record(_ stage: LatencyStage, since start: UInt64) {
    record(stage, uptimeNanoseconds() - start)
  }

  func begin(_ trace: LatencyTrace, workers: Int) {
    let now = uptimeNanoseconds()
    log.withLock { $0.begin(trace, workers: workers, at: now) }
  }

  func finish(_ traces: [LatencyTrace]) {
    guard !traces.isEmpty else { return }
    let now = uptimeNanoseconds()
    log.withLock { $0.finish(traces, at: now) }
  }

  func cancel(_ traces: [LatencyTrace]) {
    guard !traces.isEmpty else { return }
    let now = uptimeNanoseconds()
    log.withLock { log in
      for trace in traces { log.cancel(trace, at: now) }
    }
  }

  func summaries(resetting: Bool) -> [LatencySummary] {
    let current = log.withLock { log in
      defer { if resetting { log = LatencyLog() } }
      return log
    }
    return current.summaries(at: uptimeNanoseconds())
  }
}
