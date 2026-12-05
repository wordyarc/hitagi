import Foundation
import Testing

@testable import HitagiCore
@testable import HitagiPlatform

struct BatchOrderTests {
  let first = ProcessID(rawValue: 1)
  let second = ProcessID(rawValue: 2)

  func focus(_ pid: ProcessID) -> DriverMessage {
    .event(.focusObserved(pid, WindowID(rawValue: 9), afterRevision: .initial))
  }

  @Test func focusObservedBeforeADepartureWaitsForIt() {
    let list = DriverMessage.windowList(known: [], entries: [])
    let messages: [DriverMessage] = [
      focus(second), list, .event(.appHiddenChanged(first, isHidden: true)),
      .event(.appTerminated(first)), focus(first),
    ]
    #expect(
      describe(DriverMessage.deferringFocusObservations(messages)) == [
        "list", "hidden", "terminated", "focus 2", "focus 1",
      ])
  }

  @Test func batchesWithoutDeparturesKeepTheirOrder() {
    let messages: [DriverMessage] = [
      focus(second), .event(.appHiddenChanged(first, isHidden: false)), focus(first),
    ]
    #expect(
      describe(DriverMessage.deferringFocusObservations(messages)) == [
        "focus 2", "shown", "focus 1",
      ])
  }

  func describe(_ messages: [DriverMessage]) -> [String] {
    messages.map { message in
      switch message {
      case .windowList: "list"
      case .event(.focusObserved(let pid, _, _)): "focus \(pid.rawValue)"
      case .event(.appHiddenChanged(_, let isHidden)): isHidden ? "hidden" : "shown"
      case .event(.appTerminated): "terminated"
      case .event: "event"
      }
    }
  }
}

struct WindowRecoveryTests {
  let left = Monitor(
    id: MonitorID(rawValue: "left"), name: "Left",
    frame: Rect(x: 0, y: 0, width: 1000, height: 600),
    visibleFrame: Rect(x: 0, y: 25, width: 1000, height: 575), isMain: true)
  let right = Monitor(
    id: MonitorID(rawValue: "right"), name: "Right",
    frame: Rect(x: 1000, y: 0, width: 800, height: 600),
    visibleFrame: Rect(x: 1000, y: 0, width: 800, height: 600), isMain: false)

  @Test func parkedWindowsReturnToTheNearestMonitor() {
    let monitors = [left, right]
    #expect(
      WindowRecovery.recoveryFrame(
        for: Rect(x: -299, y: 599, width: 300, height: 200), on: monitors, index: 0)
        == Rect(x: 0, y: 25, width: 300, height: 200))
    #expect(
      WindowRecovery.recoveryFrame(
        for: Rect(x: 1799, y: 599, width: 300, height: 200), on: monitors, index: 1)
        == Rect(x: 1028, y: 28, width: 300, height: 200))
  }

  @Test func visibleWindowsStay() {
    #expect(
      WindowRecovery.recoveryFrame(
        for: Rect(x: 900, y: 100, width: 300, height: 200), on: [left], index: 0) == nil)
    #expect(
      WindowRecovery.recoveryFrame(
        for: Rect(x: 980, y: 580, width: 300, height: 200), on: [left], index: 0) == nil)
  }

  @Test func largeWindowsShrinkToTheScreen() {
    #expect(
      WindowRecovery.recoveryFrame(
        for: Rect(x: 999, y: 599, width: 3000, height: 2000), on: [left], index: 0)
        == Rect(x: 0, y: 25, width: 1000, height: 575))
  }
}

struct LayoutStoreTests {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "hitagi-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

  func store(bootTime: Int64) -> LayoutStore {
    LayoutStore(url: directory.appending(path: LayoutStore.fileName), bootTime: bootTime)
  }

  func layout() throws -> SavedLayout {
    var state = CoreState(config: .default)
    let pid = ProcessID(rawValue: 7)
    _ = reduce(&state, .monitorsChanged([WindowRecoveryTests().left]))
    _ = reduce(&state, .appLaunched(App(pid: pid, bundleID: nil, name: "App")))
    _ = reduce(
      &state,
      .windowCreated(
        WindowInfo(
          id: WindowID(rawValue: 1), pid: pid, title: "", subrole: "AXStandardWindow",
          frame: Rect(x: 0, y: 0, width: 100, height: 100))))
    return try #require(state.savedLayout)
  }

  @Test func layoutsSurviveOnlyWithinOneBoot() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(store(bootTime: 1).load() == nil)
    let layout = try layout()
    store(bootTime: 1).save(layout)
    #expect(store(bootTime: 1).load() == layout)
    #expect(store(bootTime: 2).load() == nil)
    try Data("{".utf8).write(to: store(bootTime: 1).url)
    #expect(store(bootTime: 1).load() == nil)
  }

  @Test func bootTimeIsKnown() {
    #expect(LayoutStore.systemBootTime() > 0)
  }
}
