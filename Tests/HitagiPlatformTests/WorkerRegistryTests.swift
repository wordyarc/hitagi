import Dispatch
import HitagiCore
import Testing

@testable import HitagiPlatform

@MainActor
struct WorkerRegistryTests {
  @Test func focusForAnAppWithoutAWorkerCountsAsApplied() {
    let revisions = FocusRevisions()
    let registry = WorkerRegistry(
      inbox: EventInbox(), focusRevisions: revisions, latency: LatencyRecorder(),
      axQueue: DispatchSerialQueue(label: "hitagi.tests.ax"), observesOnly: false)
    var router = WorkerRouter(registry: registry)
    router.noteFocusObserved()
    router.deliver(
      [ProcessID(rawValue: 1): [.focus(WindowID(rawValue: 1), Revision(rawValue: 7))]], trace: nil)
    #expect(revisions.lastApplied == Revision(rawValue: 7))
  }
}
