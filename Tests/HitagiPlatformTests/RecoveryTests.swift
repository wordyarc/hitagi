import Foundation
import Testing

@testable import HitagiConfig
@testable import HitagiCore
@testable import HitagiPlatform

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

struct SessionStoreTests {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "hitagi-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

  func store(bootSession: String) -> SessionStore {
    SessionStore(url: directory.appending(path: SessionStore.fileName), bootSession: bootSession)
  }

  func layout() throws -> SavedSession {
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
    return try #require(state.savedSession)
  }

  @Test func layoutsSurviveOnlyWithinOneBoot() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(store(bootSession: "first").load() == nil)
    let layout = try layout()
    store(bootSession: "first").save(layout)
    #expect(store(bootSession: "first").load() == layout)
    #expect(store(bootSession: "second").load() == nil)
    try Data("{".utf8).write(to: store(bootSession: "first").url)
    #expect(store(bootSession: "first").load() == nil)
  }

  @Test func bootSessionIsKnown() {
    #expect(UUID(uuidString: SessionStore.systemBootSession()) != nil)
  }

  @Test @MainActor func quittingSavesTheLastSessionAtOnce() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let queue = DispatchSerialQueue(label: "hitagi.tests.session")
    var persistence = SessionPersistence(store: store(bootSession: "first"), queue: queue)
    let layout = try layout()
    persistence.scheduleSave(on: EventMailbox())
    persistence.close(saving: layout)
    queue.sync {}
    #expect(store(bootSession: "first").load() == layout)
  }
}
