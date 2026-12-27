import Dispatch
import HitagiCore
import Testing

@testable import HitagiPlatform

@MainActor
struct WorkerPoolTests {
  @Test func focusForAnAppWithoutAWorkerCountsAsApplied() {
    let revisions = FocusRevisions()
    let pool = WorkerPool(
      mailbox: EventMailbox(), focusRevisions: revisions, latency: LatencyMonitor(),
      axQueue: DispatchSerialQueue(label: "hitagi.tests.ax"), isReadOnly: false)
    var router = WorkerRouter(pool: pool)
    router.noteFocusObserved()
    router.deliver(
      [ProcessID(rawValue: 1): [.focus(WindowID(rawValue: 1), Revision(rawValue: 7))]], trace: nil)
    #expect(revisions.lastApplied == Revision(rawValue: 7))
  }
}
