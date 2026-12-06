import HitagiCore
import Testing

@testable import HitagiPlatform

struct WindowListScheduleTests {
  let second: UInt64 = 1_000_000_000

  @Test func listsAreDueUntilTheFirstRequest() {
    #expect(WindowListSchedule().isDue(at: 0))
  }

  @Test func quietPeriodsWaitForTheIdleInterval() {
    var schedule = WindowListSchedule()
    schedule.noteRequest(at: 100 * second)
    #expect(!schedule.isDue(at: 105 * second))
    #expect(!schedule.isDue(at: 129 * second))
    #expect(schedule.isDue(at: 130 * second))
  }

  @Test func activityMakesTheNextTickDue() {
    var schedule = WindowListSchedule()
    schedule.noteRequest(at: 100 * second)
    schedule.noteActivity()
    #expect(schedule.isDue(at: 105 * second))
    schedule.noteRequest(at: 105 * second)
    #expect(!schedule.isDue(at: 110 * second))
  }
}

struct WindowListReconcilerTests {
  let own = ProcessID(rawValue: 1)
  let app = ProcessID(rawValue: 7)

  func entry(_ id: UInt32, pid: ProcessID? = nil, layer: Int = 0, isOnScreen: Bool = true)
    -> WindowListEntry
  {
    WindowListEntry(
      id: WindowID(rawValue: id), pid: pid ?? app, layer: layer, isOnScreen: isOnScreen)
  }

  @Test func knownWindowsMissingFromTheListVanished() {
    var reconciler = WindowListReconciler()
    reconciler.noteReported([WindowID(rawValue: 1), WindowID(rawValue: 2)])
    let changes = reconciler.reconcile(
      known: [WindowID(rawValue: 1), WindowID(rawValue: 2)], entries: [entry(2)], ownPID: own)
    #expect(changes == WindowListChanges(vanished: [WindowID(rawValue: 1)]))
  }

  @Test func unreportedOnScreenWindowsNameTheirOwnersOnce() {
    var reconciler = WindowListReconciler()
    reconciler.noteReported([WindowID(rawValue: 1)])
    let entries = [
      entry(1), entry(2), entry(3, pid: ProcessID(rawValue: 9)), entry(4, layer: 25),
      entry(5, isOnScreen: false), entry(6, pid: own),
    ]
    let first = reconciler.reconcile(known: [], entries: entries, ownPID: own)
    #expect(first.unknownOwners == [app, ProcessID(rawValue: 9)])
    #expect(reconciler.reconcile(known: [], entries: entries, ownPID: own).unknownOwners.isEmpty)
  }

  @Test func destroyedAndResetWindowsCountAsUnreportedAgain() {
    var reconciler = WindowListReconciler()
    reconciler.noteReported([WindowID(rawValue: 1), WindowID(rawValue: 2)])
    reconciler.noteDestroyed(WindowID(rawValue: 1))
    #expect(
      reconciler.reconcile(known: [], entries: [entry(1), entry(2)], ownPID: own).unknownOwners
        == [app])
    reconciler.reset()
    #expect(
      reconciler.reconcile(known: [], entries: [entry(2)], ownPID: own).unknownOwners == [app])
  }
}
