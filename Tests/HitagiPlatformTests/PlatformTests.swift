import CoreGraphics
import Foundation
import HitagiCore
import Synchronization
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

  @Test func coreRectsFlipBackToCocoa() {
    let rect = CGRect(x: 100, y: 50, width: 400, height: 300)
    let core = CocoaCoordinates.rect(rect, primaryHeight: 1000)
    #expect(CocoaCoordinates.cocoaRect(core, primaryHeight: 1000) == rect)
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
    (Key.h, 0x04), (.digit1, 0x12), (.slash, 0x2C), (.tab, 0x30), (.escape, 0x35),
    (.backspace, 0x33), (.forwardDelete, 0x75), (.leftSquareBracket, 0x21), (.f12, 0x6F),
    (.keypad5, 0x57),
  ])
  func keysMapToVirtualKeyCodes(_ key: Key, _ code: Int) {
    #expect(KeyCodes.code(for: key) == UInt32(code))
  }

  @Test func everyKeyHasItsOwnCode() throws {
    try #require(Set(Key.allCases.map(KeyCodes.code)).count == Key.allCases.count)
    for key in Key.allCases {
      #expect(KeyCodes.byCode[KeyCodes.code(for: key)] == key)
    }
    #expect(KeyCodes.byCode[UInt32.max] == nil)
  }

  @Test func eventTapUsesOnlyBindableModifiers() {
    #expect(KeyCodes.modifiers(for: [.maskAlphaShift, .maskNumericPad, .maskSecondaryFn]) == [])
    #expect(KeyCodes.modifiers(for: [.maskAlternate, .maskShift]) == [.option, .shift])
    #expect(KeyCodes.modifiers(for: [.maskControl, .maskCommand]) == [.control, .command])
  }

  @Test func modifiersMapToCarbonFlags() {
    #expect(KeyCodes.carbonModifiers([]) == 0)
    #expect(KeyCodes.carbonModifiers(.option) == 0x0800)
    #expect(KeyCodes.carbonModifiers([.command, .shift, .control]) == 0x0100 | 0x0200 | 0x1000)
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
          id: WindowID(rawValue: 42), pid: ProcessID(rawValue: 300), level: 0, isOnScreen: true))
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
    executor.perform(on: self) { probe in
      probe.count += 1
      done(probe.count)
    }
  }
}

@Suite(.timeLimit(.minutes(1)))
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

  @Test func jobsQueuedBeforeSourcesRunAreNotLeftWaiting() {
    let executor = RunLoopExecutor(name: "hitagi.test.worker")
    defer { executor.stop() }
    let finished = DispatchSemaphore(value: 0)
    executor.perform {
      let mode = CFRunLoopMode("hitagi.test.sources" as CFString)
      var context = CFRunLoopSourceContext()
      CFRunLoopAddSource(CFRunLoopGetCurrent(), CFRunLoopSourceCreate(nil, 0, &context), mode)
      let observer = CFRunLoopObserverCreateWithHandler(
        nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0
      ) { _, _ in
        executor.perform { finished.signal() }
        executor.runQueuedSources(in: mode)
      }
      CFRunLoopAddObserver(CFRunLoopGetCurrent(), observer, .commonModes)
    }
    #expect(finished.wait(timeout: .now() + 2) == .success)
  }

  @Test func everyPassReceivesTheMessagesQueuedBeforeIt() throws {
    let executor = RunLoopExecutor(name: "hitagi.test.worker")
    defer { executor.stop() }
    let finished = DispatchSemaphore(value: 0)
    let received = Mutex<[Int]>([])
    executor.perform {
      let mode = CFRunLoopMode("hitagi.test.messages" as CFString)
      let messages = MessageCounter()
      CFRunLoopAddSource(CFRunLoopGetCurrent(), messages.source, mode)
      let observer = CFRunLoopObserverCreateWithHandler(
        nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0
      ) { _, _ in
        for _ in 0..<3 {
          messages.send()
          executor.runQueuedSources(in: mode)
          received.withLock { $0.append(messages.count) }
        }
        finished.signal()
      }
      CFRunLoopAddObserver(CFRunLoopGetCurrent(), observer, .commonModes)
    }
    #expect(finished.wait(timeout: .now() + 2) == .success)
    #expect(received.withLock { $0 } == [1, 2, 3])
  }
}

private final class MessageCounter {
  private(set) var count = 0
  private var port: CFMachPort?

  var source: CFRunLoopSource? { CFMachPortCreateRunLoopSource(nil, port, 0) }

  init() {
    var context = CFMachPortContext()
    context.info = Unmanaged.passUnretained(self).toOpaque()
    port = CFMachPortCreate(
      nil,
      { _, _, _, info in
        Unmanaged<MessageCounter>.fromOpaque(info!).takeUnretainedValue().count += 1
      }, &context, nil)
  }

  deinit {
    CFMachPortInvalidate(port)
  }

  func send() {
    var header = mach_msg_header_t()
    header.msgh_bits = mach_msg_bits_t(MACH_MSG_TYPE_MAKE_SEND)
    header.msgh_remote_port = CFMachPortGetPort(port)
    header.msgh_size = mach_msg_size_t(MemoryLayout<mach_msg_header_t>.size)
    mach_msg(&header, MACH_SEND_MSG, header.msgh_size, 0, 0, 0, 0)
  }
}

struct ShellTests {
  @Test func launchdSearchPathGainsTheBundleAndPackageManagers() {
    let environment = Shell.environment(
      inheriting: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/me"],
      executableDirectory: "/Applications/Hitagi.app/Contents/MacOS")
    #expect(
      environment["PATH"]
        == "/Applications/Hitagi.app/Contents/MacOS:/opt/homebrew/bin:/opt/homebrew/sbin:"
        + "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    #expect(environment["HOME"] == "/Users/me")
  }

  @Test func inheritedDirectoriesKeepTheirOrder() {
    let environment = Shell.environment(
      inheriting: ["PATH": "/Users/me/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin"],
      executableDirectory: nil)
    #expect(
      environment["PATH"]
        == "/opt/homebrew/sbin:/Users/me/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin")
  }

  @Test func missingSearchPathFallsBackToTheSystemDefault() {
    #expect(
      Shell.environment(inheriting: [:], executableDirectory: nil)["PATH"]
        == "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
  }
}
