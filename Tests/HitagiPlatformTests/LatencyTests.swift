import Foundation
import HitagiCore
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
    #expect(log.summaries(at: 4_000).isEmpty)
    log.finish([trace], at: 9_000)
    log.finish([trace], at: 12_000)
    #expect(
      log.summaries(at: 12_000) == [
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
    #expect(
      log.summaries(at: LatencyLog.traceLifetime + 1) == [LatencySummary(stage: .expired, count: 1)]
    )
  }

  @Test func lateResultsExpireOnceEvenWithoutNewHotkeys() {
    var log = LatencyLog()
    let trace = LatencyTrace(id: 1, start: 20)
    let deadline = trace.start + LatencyLog.traceLifetime
    log.begin(trace, workers: 2, at: 30)
    log.finish([trace], at: deadline - 1)
    #expect(log.summaries(at: deadline - 1).isEmpty)
    let result = [LatencySummary(stage: .expired, count: 1)]
    #expect(log.summaries(at: deadline) == result)
    log.finish([trace], at: deadline)
    log.cancel(trace, at: deadline + 1)
    #expect(log.summaries(at: deadline + 1) == result)
  }

  @Test func stalledWorkersKeepTheLatestMeasurementsAndPlacement() throws {
    var log = LatencyLog()
    var inbox = WorkerInbox()
    let window = WindowID(rawValue: 1)
    let submissions = LatencyLog.sampleCapacity * 3 + 7
    for i in 1...submissions {
      let time = UInt64(i)
      let trace = LatencyTrace(id: time * 2, start: time)
      let revision = Revision(rawValue: time)
      log.begin(trace, workers: 2, at: time)
      log.finish([trace], at: time)
      inbox.add(
        [.place(window, .hidden(Point(x: 1, y: 2)), revision), .focus(window, revision)],
        trace: trace, at: time)
      _ = inbox.skipFocus()
    }
    let batch = inbox.take()
    #expect(batch.submittedAt == 1)
    #expect(batch.hidden.map(\.revision.rawValue) == [UInt64(submissions)])
    #expect(batch.traces.count == LatencyLog.sampleCapacity)
    let now = UInt64(submissions + 1)
    log.finish(batch.traces, at: now)
    let summaries = log.summaries(at: now)
    let total = try #require(summaries.first { $0.stage == .total })
    #expect(total.count == LatencyLog.sampleCapacity)
    #expect(total.max == UInt64(LatencyLog.sampleCapacity))
    #expect(summaries.last == LatencySummary(stage: .dropped, count: submissions - total.count))
    #expect(inbox.take().traces.isEmpty)
  }

  @Test func retiringTwoWorkersCancelsTheirSharedTraceOnce() {
    let recorder = LatencyRecorder()
    let trace = LatencyTrace(id: 1, start: uptimeNanoseconds())
    recorder.begin(trace, workers: 3)
    recorder.cancel([trace])
    recorder.cancel([trace])
    recorder.finish([trace])
    #expect(recorder.summaries(resetting: true) == [LatencySummary(stage: .dropped, count: 1)])
    recorder.finish([trace])
    #expect(recorder.summaries(resetting: false).isEmpty)
  }

  @Test func lostMeasurementsAreCountsWithoutPercentiles() throws {
    let summaries = [
      LatencySummary(stage: .expired, count: 5), LatencySummary(stage: .dropped, count: 3),
    ]
    let rows = try table(in: QueryRenderer.render(summaries, json: false))
    #expect(
      rows.suffix(2) == [
        ["expired", "5", "-", "-", "-", "-"], ["dropped", "3", "-", "-", "-", "-"],
      ])
    let json = QueryRenderer.render(summaries, json: true)
    let stages = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
    #expect(stages?.first?["count"] as? Int == 5)
    #expect(stages?.last?["p95Ms"] == nil)
  }

  @Test func monitorResetsOnRequest() {
    let recorder = LatencyRecorder()
    recorder.record(.hotkey, 2_000_000)
    #expect(recorder.summaries(resetting: true).map(\.stage) == [.hotkey])
    #expect(recorder.summaries(resetting: false).isEmpty)
  }

  @Test func deliveryIsAttributedToTheSourceAtPressTime() {
    let recorder = LatencyRecorder()
    let key = Hotkey(.option, .digit2)
    recorder.record(KeyPress(hotkey: key, source: .tap, received: 100, delay: 10))
    recorder.record(KeyPress(hotkey: key, source: .carbon, received: 200, delay: 80))
    let samples = recorder.summaries(resetting: true)
    #expect(samples.first { $0.stage == .hotkey }?.count == 2)
    #expect(samples.first { $0.stage == .tap }?.max == 10)
    #expect(samples.first { $0.stage == .carbon }?.p50 == 80)
    #expect(recorder.summaries(resetting: false).isEmpty)
  }

  @Test func reportHasARowAndALegendLineForEveryStage() throws {
    let report = QueryRenderer.render(
      [
        LatencySummary(
          stage: .hotkey, count: 3, p50: 120_000, p95: 1_250_000, p99: 1_250_000, max: 2_000_000)
      ],
      json: false)
    let rows = try table(in: report)
    let stages = LatencyStage.allCases.map(\.rawValue)
    #expect(rows.first == ["stage", "count", "p50", "p95", "p99", "max"])
    #expect(rows.dropFirst().map(\.first) == stages)
    #expect(rows.allSatisfy { $0.count == 6 })
    #expect(rows[1] == ["hotkey", "3", "0.12", "1.25", "1.25", "2.00"])
    #expect(rows[2] == ["model", "0", "-", "-", "-", "-"])
    let legend = report.split(separator: "\n").suffix(stages.count)
    #expect(legend.map { $0.split(separator: " ").first.map(String.init) } == stages)
  }

  @Test func longValuesKeepColumnsApart() throws {
    let report = QueryRenderer.render(
      [
        LatencySummary(
          stage: .apply, count: 12_345_678_901, p50: 1, p95: 1, p99: 1, max: 123_456_789_000_000)
      ], json: false)
    let row = try table(in: report).first { $0.first == "apply" }
    #expect(row == ["apply", "12345678901", "0.00", "0.00", "0.00", "123456789.00"])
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

  private func table(in report: String) throws -> [[String]] {
    let table = try #require(report.components(separatedBy: "\n\n").first)
    return table.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
  }
}
