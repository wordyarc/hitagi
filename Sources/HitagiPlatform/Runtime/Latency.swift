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
}

struct LatencyTrace: Hashable, Sendable {
  let id: UInt64
  let start: UInt64
}

struct LatencySummary: Hashable, Sendable {
  let stage: LatencyStage
  let count: Int
  let p50: UInt64
  let p95: UInt64
  let p99: UInt64
  let max: UInt64
}

struct LatencySamples: Sendable {
  let capacity: Int
  private(set) var count = 0
  private var values: [UInt64] = []
  private var next = 0

  init(capacity: Int) {
    self.capacity = capacity
  }

  mutating func record(_ value: UInt64) {
    if values.count < capacity {
      values.append(value)
    } else {
      values[next] = value
    }
    next = (next + 1) % capacity
    count += 1
  }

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

  private struct PendingTrace: Sendable {
    let start: UInt64
    var remaining: Int
  }

  private var samples: [LatencyStage: LatencySamples] = [:]
  private var pending: [UInt64: PendingTrace] = [:]

  var summaries: [LatencySummary] {
    LatencyStage.allCases.compactMap { samples[$0]?.summary(of: $0) }
  }

  mutating func record(_ stage: LatencyStage, _ duration: UInt64) {
    samples[stage, default: LatencySamples(capacity: Self.sampleCapacity)].record(duration)
  }

  mutating func begin(_ trace: LatencyTrace, workers: Int, at now: UInt64) {
    pending = pending.filter { $0.value.start + Self.traceLifetime > now }
    pending[trace.id] = PendingTrace(start: trace.start, remaining: workers)
  }

  mutating func finish(_ traces: [LatencyTrace], at now: UInt64) {
    for trace in traces {
      guard var entry = pending.removeValue(forKey: trace.id) else { continue }
      entry.remaining -= 1
      if entry.remaining > 0 {
        pending[trace.id] = entry
      } else {
        record(.total, now - min(entry.start, now))
      }
    }
  }
}

final class LatencyMonitor: Sendable {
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

  func summaries(resetting: Bool) -> [LatencySummary] {
    let current = log.withLock { log in
      defer { if resetting { log = LatencyLog() } }
      return log
    }
    return current.summaries
  }
}
