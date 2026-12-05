import Foundation
import Testing

@testable import HitagiPlatform

struct LatencyTests {
  @Test func percentilesUseNearestRank() throws {
    var samples = LatencySamples(capacity: 100)
    for value in (1...100).reversed() {
      samples.record(UInt64(value))
    }
    let summary = try #require(samples.summary(of: .reduce))
    #expect(
      summary == LatencySummary(stage: .reduce, count: 100, p50: 50, p95: 95, p99: 99, max: 100))
  }

  @Test func onlyTheLatestSamplesCount() throws {
    var samples = LatencySamples(capacity: 4)
    for value in 1...10 {
      samples.record(UInt64(value))
    }
    let summary = try #require(samples.summary(of: .apply))
    #expect(summary.count == 10)
    #expect(summary.p50 == 8)
    #expect(summary.max == 10)
    #expect(LatencySamples(capacity: 4).summary(of: .apply) == nil)
  }

  @Test func totalIsRecordedWhenTheLastWorkerFinishes() {
    var log = LatencyLog()
    let trace = LatencyTrace(id: 1, start: 1_000)
    log.begin(trace, workers: 2, at: 1_500)
    log.finish([trace], at: 4_000)
    #expect(log.summaries.isEmpty)
    log.finish([trace], at: 9_000)
    log.finish([trace], at: 12_000)
    #expect(
      log.summaries == [
        LatencySummary(stage: .total, count: 1, p50: 8_000, p95: 8_000, p99: 8_000, max: 8_000)
      ])
  }

  @Test func abandonedTracesExpire() {
    var log = LatencyLog()
    let abandoned = LatencyTrace(id: 1, start: 0)
    log.begin(abandoned, workers: 1, at: 0)
    log.begin(
      LatencyTrace(id: 2, start: LatencyLog.traceLifetime), workers: 1, at: LatencyLog.traceLifetime
    )
    log.finish([abandoned], at: LatencyLog.traceLifetime + 1)
    #expect(log.summaries.isEmpty)
  }

  @Test func monitorResetsOnRequest() {
    let monitor = LatencyMonitor()
    monitor.record(.hotkey, 2_000_000)
    #expect(monitor.summaries(resetting: true).map(\.stage) == [.hotkey])
    #expect(monitor.summaries(resetting: false).isEmpty)
  }

  @Test func reportListsEveryStageWithALegend() {
    let report = QueryRenderer.render(
      [
        LatencySummary(
          stage: .hotkey, count: 3, p50: 120_000, p95: 1_250_000, p99: 1_250_000, max: 2_000_000)
      ],
      json: false)
    let lines = report.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(lines[0] == "stage       count      p50      p95      p99      max")
    #expect(lines[1] == "hotkey          3     0.12     1.25     1.25     2.00")
    #expect(lines[2] == "reduce          0        -        -        -        -")
    #expect(report.contains("total   key press until the last app has applied its effects"))
  }

  @Test func longValuesKeepColumnsApart() {
    let report = QueryRenderer.render(
      [
        LatencySummary(
          stage: .apply, count: 12_345_678_901, p50: 1, p95: 1, p99: 1, max: 123_456_789_000_000)
      ], json: false)
    #expect(report.contains("apply    12345678901     0.00     0.00     0.00 123456789.00"))
  }

  @Test func jsonReportIsDecodable() throws {
    let report = QueryRenderer.render(
      [
        LatencySummary(
          stage: .total, count: 1, p50: 16_400_000, p95: 16_400_000, p99: 16_400_000,
          max: 16_400_000)
      ],
      json: true)
    let stages = try JSONSerialization.jsonObject(with: Data(report.utf8)) as? [[String: Any]]
    #expect(stages?.first?["stage"] as? String == "total")
    #expect(stages?.first?["p95Ms"] as? Double == 16.4)
  }
}
