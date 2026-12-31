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

  @Test func onlyPlacementsAndFocusInterruptASnapshot() {
    var inbox = WorkerInbox()
    #expect(inbox.takeInterruption() == nil)
    inbox.add(.focus(first, Revision(rawValue: 1)))
    #expect(inbox.takeInterruption()?.focus?.window == first)
    #expect(inbox.take().isEmpty)
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 2)))
    #expect(inbox.takeInterruption()?.shown.map(\.window) == [first])
    #expect(inbox.take().isEmpty)
  }

  @Test(arguments: [AppEffect.snapshot, .close(WindowID(rawValue: 2))])
  func placementsWaitBehindOtherWorkForTheNextDrain(_ effect: AppEffect) {
    var inbox = WorkerInbox()
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 1)))
    inbox.add(effect)
    #expect(inbox.takeInterruption() == nil)
    let batch = inbox.take()
    #expect(batch.shown.map(\.window) == [first])
    #expect(batch.wantsSnapshot == (effect == .snapshot))
    #expect(batch.closes == (effect == .snapshot ? [] : [second]))
  }

  @Test func closeAndDestructionDropPendingPlacements() {
    var inbox = WorkerInbox()
    inbox.add(.place(first, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.place(second, .frame(frame), Revision(rawValue: 1)))
    inbox.add(.close(first))
    inbox.add(.close(first))
    inbox.add(.close(second))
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
    #expect(inbox.skipFocus().focus == PendingFocus(window: first, revision: Revision(rawValue: 3)))
    let batch = inbox.take()
    #expect(batch.focus == nil)
    #expect(batch.shown.count == 1)
  }

  @Test func skippedFocusAloneCannotBeTimedAgainstALaterPlacement() {
    var inbox = WorkerInbox()
    let trace = LatencyTrace(id: 1, start: 10)
    inbox.add([.focus(first, Revision(rawValue: 1))], trace: trace, at: 20)
    #expect(inbox.skipFocus().cancelled == [trace])
    inbox.add([.place(first, .frame(frame), Revision(rawValue: 2))], trace: nil, at: 100)
    let batch = inbox.take()
    #expect(batch.traces.isEmpty)
    #expect(batch.submittedAt == 100)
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
