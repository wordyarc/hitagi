import HitagiCore
import Testing

@testable import HitagiPlatform

struct WorkerInboxTests {
  let pid = ProcessID(rawValue: 1)
  let first = WindowID(rawValue: 1)
  let second = WindowID(rawValue: 2)
  let frame = Rect(x: 0, y: 0, width: 100, height: 100)

  @Test func lastPlacementPerWindowWins() {
    var inbox = WorkerInbox()
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.place(first, .hidden(Point(x: 9, y: 9)), Revision(rawValue: 2)))
    let batch = inbox.take()
    #expect(batch.shown.isEmpty)
    #expect(
      batch.hidden == [
        PendingPlacement(
          window: first, placement: .hidden(Point(x: 9, y: 9)), revision: Revision(rawValue: 2))
      ])
    #expect(inbox.take().isEmpty)
  }

  @Test func batchShowsBeforeFocusBeforeHides() {
    var inbox = WorkerInbox()
    inbox.add(.place(second, .hidden(Point(x: 1, y: 1)), Revision(rawValue: 1)))
    inbox.add(.focus(first, Revision(rawValue: 1)))
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.snapshot)
    inbox.add(.snapshot)
    let batch = inbox.take()
    #expect(batch.shown.map(\.window) == [first])
    #expect(batch.focus == PendingFocus(window: first, revision: Revision(rawValue: 1)))
    #expect(batch.hidden.map(\.window) == [second])
    #expect(batch.wantsSnapshot)
  }

  @Test func closeAndDestructionDropPendingPlacements() {
    var inbox = WorkerInbox()
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.place(second, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.close(first))
    inbox.discard(second)
    let batch = inbox.take()
    #expect(batch.shown.isEmpty)
    #expect(batch.closes == [first])
  }

  @Test func restoreKeepsNewerTargets() {
    var inbox = WorkerInbox()
    let stale = PendingPlacement(
      window: first, placement: .frame(frame), revision: Revision(rawValue: 1))
    let untouched = PendingPlacement(
      window: second, placement: .frame(frame), revision: Revision(rawValue: 1))
    inbox.add(.place(first, .hidden(Point(x: 0, y: 0)), Revision(rawValue: 2)))
    inbox.restore([stale, untouched])
    let batch = inbox.take()
    #expect(batch.hidden.map(\.revision) == [Revision(rawValue: 2)])
    #expect(batch.shown == [untouched])
  }

  @Test func batchesCarryTracesAndTheFirstSubmitTime() {
    var inbox = WorkerInbox()
    let first = LatencyTrace(id: 1, start: 10)
    let second = LatencyTrace(id: 2, start: 20)
    inbox.add([.place(self.first, .frame(frame), Revision(rawValue: 1))], trace: first, at: 30)
    inbox.add([.focus(self.first, Revision(rawValue: 2))], trace: second, at: 40)
    let batch = inbox.take()
    #expect(batch.traces == [first, second])
    #expect(batch.submittedAt == 30)
    #expect(batch.changesWindows)
    let next = inbox.take()
    #expect(next.traces.isEmpty)
    #expect(next.submittedAt == nil)
  }

  @Test func snapshotsAloneDoNotChangeWindows() {
    var inbox = WorkerInbox()
    inbox.add([.snapshot], trace: nil, at: 1)
    let batch = inbox.take()
    #expect(!batch.changesWindows)
    #expect(!batch.isEmpty)
  }

  @Test func focusCanBeTakenWithoutPlacements() {
    var inbox = WorkerInbox()
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 3)))
    inbox.add(.focus(first, Revision(rawValue: 3)))
    #expect(inbox.takeFocus() == PendingFocus(window: first, revision: Revision(rawValue: 3)))
    let batch = inbox.take()
    #expect(batch.focus == nil)
    #expect(batch.shown.count == 1)
  }
}

struct FocusRevisionsTests {
  @Test func newerRequestsSupersedeOlderOnes() {
    let revisions = FocusRevisions()
    revisions.request(Revision(rawValue: 4))
    revisions.request(Revision(rawValue: 2))
    #expect(revisions.isSuperseded(Revision(rawValue: 3)))
    #expect(!revisions.isSuperseded(Revision(rawValue: 4)))
  }

  @Test func appliedRevisionOnlyGrows() {
    let revisions = FocusRevisions()
    revisions.markApplied(Revision(rawValue: 5))
    revisions.markApplied(Revision(rawValue: 3))
    #expect(revisions.lastApplied == Revision(rawValue: 5))
  }
}

struct RoutedEffectsTests {
  private let first = ProcessID(rawValue: 1)
  private let second = ProcessID(rawValue: 2)
  private let revision = Revision(rawValue: 7)

  private func place(_ raw: UInt32) -> AppEffect {
    .place(WindowID(rawValue: raw), .frame(Rect(x: 0, y: 0, width: 10, height: 10)), revision)
  }

  private var focus: AppEffect {
    .focus(WindowID(rawValue: 1), revision)
  }

  @Test func focusGoesToTheWorkerOnceHitagiOwnsTheFocus() {
    let routed = RoutedEffects(
      [first: [place(1), focus]], workers: [first: "first"], adoptsSystemFocus: false)
    #expect(routed.batches.map(\.worker) == ["first"])
    #expect(routed.batches.map(\.effects) == [[place(1), focus]])
    #expect(routed.requestedFocus == [revision])
    #expect(routed.settledFocus.isEmpty)
  }

  @Test func focusIsSettledAtOnceWhileTheSystemFocusIsAdopted() {
    let routed = RoutedEffects(
      [first: [place(1), focus]], workers: [first: "first"], adoptsSystemFocus: true)
    #expect(routed.batches.map(\.effects) == [[place(1)]])
    #expect(routed.settledFocus == [revision])
  }

  @Test func focusOfAnAppWithoutAWorkerIsSettledAndItsEffectsDropped() {
    let routed = RoutedEffects(
      [first: [place(1), focus], second: [place(2)]], workers: [second: "second"],
      adoptsSystemFocus: false)
    #expect(routed.batches.map(\.worker) == ["second"])
    #expect(routed.batches.map(\.effects) == [[place(2)]])
    #expect(routed.settledFocus == [revision])
  }

  @Test(arguments: [false, true], [false, true])
  func everyRequestedFocusIsEitherSubmittedOrSettled(adoptsSystemFocus: Bool, hasWorker: Bool) {
    let routed = RoutedEffects(
      [first: [focus, place(1)], second: [place(2)]],
      workers: hasWorker ? [first: "first", second: "second"] : [second: "second"],
      adoptsSystemFocus: adoptsSystemFocus)
    let submitted = routed.batches.flatMap(\.effects).compactMap { effect -> Revision? in
      if case .focus(_, let revision) = effect { revision } else { nil }
    }
    #expect(routed.requestedFocus.sorted() == (submitted + routed.settledFocus).sorted())
    #expect(Set(submitted).isDisjoint(with: routed.settledFocus))
  }

  @Test func appsAreServedInProcessOrderAndKeepTheirEffectOrder() {
    let routed = RoutedEffects(
      [second: [place(3), place(2)], first: [place(1)]],
      workers: [first: "first", second: "second"], adoptsSystemFocus: false)
    #expect(routed.batches.map(\.worker) == ["first", "second"])
    #expect(routed.batches.map(\.effects) == [[place(1)], [place(3), place(2)]])
  }
}
