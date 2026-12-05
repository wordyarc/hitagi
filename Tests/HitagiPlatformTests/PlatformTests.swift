import CoreGraphics
import Foundation
import HitagiCore
import Testing

@testable import HitagiPlatform

struct CoordinateTests {
  @Test func cocoaRectsAreFlippedAgainstThePrimaryScreen() {
    let rect = CGRect(x: 100, y: 50, width: 400, height: 300)
    #expect(
      CocoaCoordinates.rect(rect, primaryHeight: 1000)
        == Rect(x: 100, y: 650, width: 400, height: 300))
  }

  @Test func screensAboveThePrimaryGetNegativeY() {
    let rect = CGRect(x: 0, y: 1000, width: 1920, height: 1080)
    #expect(CocoaCoordinates.rect(rect, primaryHeight: 1000).y == -1080)
  }

  @Test func pointsAreFlipped() {
    #expect(
      CocoaCoordinates.point(CGPoint(x: 10, y: 990), primaryHeight: 1000) == Point(x: 10, y: 10))
  }

  @Test func closenessUsesOnePointTolerance() {
    let rect = Rect(x: 0, y: 0, width: 100, height: 100)
    #expect(rect.isClose(to: Rect(x: 0.6, y: -1, width: 101, height: 100)))
    #expect(!rect.isClose(to: Rect(x: 0, y: 0, width: 102, height: 100)))
  }
}

struct KeyCodeTests {
  @Test(arguments: [
    ("h", 0x04), ("H", 0x04), ("1", 0x12), ("slash", 0x2C), ("tab", 0x30), ("escape", 0x35),
    ("backspace", 0x33), ("leftSquareBracket", 0x21), ("f12", 0x6F), ("keypad5", 0x57),
  ])
  func knownKeysMapToVirtualKeyCodes(_ key: String, _ code: Int) {
    #expect(KeyCodes.code(for: key) == UInt32(code))
  }

  @Test func unknownKeysAreRejected() {
    #expect(KeyCodes.code(for: "hyper") == nil)
  }

  @Test func modifiersMapToCarbonFlags() {
    #expect(KeyCodes.carbonModifiers([]) == 0)
    #expect(KeyCodes.carbonModifiers(.option) == 0x0800)
    #expect(KeyCodes.carbonModifiers([.command, .shift, .control]) == 0x0100 | 0x0200 | 0x1000)
  }

  @Test func defaultBindingsUseKnownKeys() {
    let keys = Config.default.modes.flatMap(\.bindings).map(\.hotkey.key)
    #expect(keys.allSatisfy { KeyCodes.code(for: $0) != nil })
  }
}

struct WindowListTests {
  @Test func entriesAreParsedFromWindowInfo() {
    let info: [String: Any] = [
      kCGWindowNumber as String: NSNumber(value: 42),
      kCGWindowOwnerPID as String: NSNumber(value: 300),
      kCGWindowLayer as String: NSNumber(value: 0),
      kCGWindowIsOnscreen as String: NSNumber(value: true),
    ]
    #expect(
      WindowList.entry(info)
        == WindowListEntry(
          id: WindowID(rawValue: 42), pid: ProcessID(rawValue: 300), layer: 0, isOnScreen: true))
  }

  @Test func offscreenIsTheDefault() {
    let info: [String: Any] = [
      kCGWindowNumber as String: NSNumber(value: 1),
      kCGWindowOwnerPID as String: NSNumber(value: 2),
      kCGWindowLayer as String: NSNumber(value: 25),
    ]
    #expect(WindowList.entry(info)?.isOnScreen == false)
    #expect(WindowList.entry([:]) == nil)
  }
}

actor ExecutorProbe {
  let executor = RunLoopExecutor(name: "hitagi.test.worker")
  var count = 0

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  func increment() -> String? {
    count += 1
    return Thread.current.name
  }

  nonisolated func incrementOnRunLoop(_ done: @escaping @Sendable (Int) -> Void) {
    executor.perform { [self] in
      let count = assumeIsolated { probe in
        probe.count += 1
        return probe.count
      }
      done(count)
    }
  }
}

struct RunLoopExecutorTests {
  @Test func actorJobsRunOnTheDedicatedThread() async {
    let probe = ExecutorProbe()
    #expect(await probe.increment() == "hitagi.test.worker")
    #expect(await probe.count == 1)
    probe.executor.stop()
  }

  @Test func runLoopBlocksCanEnterTheActor() async {
    let probe = ExecutorProbe()
    _ = await probe.increment()
    let count = await withCheckedContinuation { continuation in
      probe.incrementOnRunLoop { continuation.resume(returning: $0) }
    }
    #expect(count == 2)
    probe.executor.stop()
  }
}
