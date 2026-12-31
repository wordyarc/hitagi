import ApplicationServices
import CoreGraphics
import HitagiCore
import Testing

@testable import HitagiPlatform

struct FrameWriteTests {
  private func display(_ point: Point) -> CGDirectDisplayID? {
    switch point.x {
    case 0..<1000: 1
    case 1000..<2000: 2
    default: nil
    }
  }

  private func plan(from known: Rect, to target: Rect) -> [FrameWrite] {
    FrameWrite.plan(from: known, to: target, display: display) { id in
      Rect(x: id == 1 ? 0 : 1000, y: 0, width: 1000, height: 800)
    }
  }

  @Test(arguments: [
    Rect(x: 0, y: 400, width: 1000, height: 400),
    Rect(x: 500, y: 0, width: 500, height: 800),
    Rect(x: 500, y: 400, width: 500, height: 400),
  ])
  func shrinkBeforeMovingWhenTheOldSizeWouldBeClamped(target: Rect) throws {
    let known = Rect(x: 0, y: 0, width: 1000, height: 800)
    let writes = plan(from: known, to: target)
    #expect(writes == [.size(target.size), .position(target.origin)])
    var frame = known
    try FrameWrite.apply(writes) { step in
      switch step {
      case .size(let size): frame = Rect(origin: frame.origin, size: size)
      case .position(let point):
        frame.x = min(point.x, known.maxX - frame.width)
        frame.y = min(point.y, known.maxY - frame.height)
      default: Issue.record("Unexpected write")
      }
    }
    #expect(frame == target)
  }

  @Test func shrinkingOnANegativeDisplayUsesItsOwnEdges() {
    let known = Rect(x: -1200, y: -800, width: 1200, height: 800)
    let target = Rect(x: -600, y: -400, width: 600, height: 400)
    let steps = FrameWrite.plan(
      from: known, to: target, display: { _ in 3 }, bounds: { _ in known })
    #expect(steps == [.size(target.size), .position(target.origin)])
  }

  @Test func shrinkingUsesTheSameNumberOfDisplayQueries() {
    let known = Rect(x: 0, y: 0, width: 1000, height: 800)
    let target = Rect(x: 500, y: 0, width: 500, height: 800)
    var lookups = 0
    let writes = FrameWrite.plan(
      from: known, to: target,
      display: { point in
        lookups += 1
        return display(point)
      },
      bounds: { _ in
        lookups += 1
        return known
      })
    #expect(lookups == 3)
    #expect(writes.count == 2)
  }

  @Test func crossingTheSeamWhileShrinkingUsesTheDestinationCenter() {
    let known = Rect(x: 0, y: 0, width: 1000, height: 800)
    let target = Rect(x: 800, y: 0, width: 400, height: 400)
    #expect(
      plan(from: known, to: target) == [
        .size(target.size), .position(target.origin), .size(target.size),
        .resizeAfterDisplayChange(target.size),
      ])
  }

  @Test(arguments: [
    Rect(x: 500, y: 400, width: 300, height: 300),
    Rect(x: 800, y: 50, width: 350, height: 300),
    Rect(x: 100, y: 420, width: 550, height: 300),
    Rect(x: 510, y: 50, width: 300, height: 450),
    Rect(x: 100, y: 100, width: 600, height: 500),
  ])
  func keepPositionFirstWhenTheOldSizeFitsTheTargetIsClippedOrAnAxisGrows(target: Rect) {
    let known = Rect(x: 0, y: 0, width: 500, height: 400)
    #expect(plan(from: known, to: target) == [.position(target.origin), .size(target.size)])
  }

  @Test(arguments: [AXError.attributeUnsupported, .cannotComplete, .invalidUIElement])
  func rejectedShrinkStillMovesAResponsiveWindow(code: AXError) {
    let known = Rect(x: 0, y: 0, width: 1000, height: 800)
    let target = Rect(x: 500, y: 0, width: 500, height: 800)
    var attempted: [FrameWrite] = []
    #expect(throws: AXFailure(code: code)) {
      try FrameWrite.apply(plan(from: known, to: target)) { step throws(AXFailure) in
        attempted.append(step)
        if case .size = step { throw AXFailure(code: code) }
      }
    }
    let expected: [FrameWrite] =
      code == .attributeUnsupported
      ? [.size(target.size), .position(target.origin)] : [.size(target.size)]
    #expect(attempted == expected)
  }

  @Test func nothingIsWrittenWithinAPoint() {
    let known = Rect(x: 10, y: 10, width: 500, height: 400)
    #expect(plan(from: known, to: Rect(x: 10.5, y: 9.5, width: 500.8, height: 400)).isEmpty)
  }

  @Test func onlyWhatChangedIsWritten() {
    let known = Rect(x: 10, y: 10, width: 500, height: 400)
    #expect(
      plan(from: known, to: Rect(x: 100, y: 10, width: 500, height: 400))
        == [.position(Point(x: 100, y: 10))])
    #expect(
      plan(from: known, to: Rect(x: 10, y: 10, width: 300, height: 400))
        == [.size(Size(width: 300, height: 400))])
  }

  @Test func movingWithinADisplayPlacesBeforeResizing() {
    let target = Rect(x: 200, y: 20, width: 300, height: 300)
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 500, height: 400), to: target)
        == [.position(target.origin), .size(target.size)])
  }

  @Test func movingAcrossDisplaysResizesOnBothSidesAndOnceTheAppNoticesTheMove() {
    let target = Rect(x: 1200, y: 20, width: 300, height: 300)
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 500, height: 400), to: target)
        == [
          .size(target.size), .position(target.origin), .size(target.size),
          .resizeAfterDisplayChange(target.size),
        ])
  }

  @Test func windowsShownFromOffEveryDisplayAreNotCheckedAfterTheMove() {
    let target = Rect(x: 1200, y: 20, width: 300, height: 300)
    #expect(
      plan(from: Rect(x: 1999, y: 10, width: 500, height: 400), to: target)
        == [.size(target.size), .position(target.origin), .size(target.size)])
  }

  @Test func targetsOffEveryDisplayKeepTheirRightEdge() {
    let target = Rect(x: -400, y: 20, width: 300, height: 300)
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 500, height: 400), to: target)
        == [.size(target.size), .alignRight(edge: -100, top: 20)])
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 300, height: 300), to: target)
        == [.position(Point(x: -400, y: 20))])
    #expect(plan(from: Rect(x: -400, y: 20, width: 300, height: 300), to: target).isEmpty)
  }

  @Test func narrowerWindowsOffEveryDisplayAlignByTheirOwnWidth() {
    let target = Rect(x: -400, y: 20, width: 300.5, height: 300)
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 300, height: 300), to: target)
        == [.position(Point(x: -399.5, y: 20))])
  }
}

struct ObservationBufferTests {
  @Test func notificationsAboutUnknownWindowsAreDropped() {
    var buffer = ObservationBuffer<Int>()
    buffer.record(kAXMovedNotification, from: 1, window: nil)
    buffer.record(kAXUIElementDestroyedNotification, from: 1, window: nil)
    #expect(buffer.isEmpty)
  }

  @Test func notificationsAreSortedByKind() {
    var buffer = ObservationBuffer<Int>()
    let window = WindowID(rawValue: 4)
    buffer.record(kAXWindowCreatedNotification, from: 7, window: nil)
    buffer.record(kAXMovedNotification, from: 1, window: window)
    buffer.record(kAXResizedNotification, from: 1, window: window)
    buffer.record(kAXTitleChangedNotification, from: 1, window: window)
    buffer.record(kAXWindowMiniaturizedNotification, from: 1, window: window)
    buffer.record(kAXWindowDeminiaturizedNotification, from: 1, window: window)
    buffer.record(kAXUIElementDestroyedNotification, from: 1, window: window)
    buffer.record(kAXApplicationActivatedNotification, from: 0, window: nil)
    #expect(buffer.created == [7])
    #expect(buffer.frames == [window])
    #expect(buffer.titles == [window])
    #expect(buffer.minimized == [window: false])
    #expect(buffer.destroyed == [window])
    #expect(buffer.focusChanged)
  }
}

struct UnidentifiedWindowsTests {
  @Test func attemptsGetRarerAndEnd() {
    var windows = UnidentifiedWindows<Int>()
    #expect(windows.nextDelay == nil)
    var delays: [Double] = []
    while windows.noteAttempt(1), delays.count < 10 {
      delays.append(windows.nextDelay ?? 0)
    }
    #expect(delays == [0.05, 0.1, 0.2, 0.4, 0.8])
    #expect(windows.windows.isEmpty)
    #expect(windows.nextDelay == nil)
  }

  @Test func theNewestWindowSetsThePace() {
    var windows = UnidentifiedWindows<Int>()
    for _ in 0..<3 {
      _ = windows.noteAttempt(1)
    }
    _ = windows.noteAttempt(2)
    #expect(windows.nextDelay == 0.05)
    let removals = [windows.remove(2), windows.remove(2)]
    #expect(removals == [true, false])
    #expect(windows.nextDelay == 0.2)
  }
}

struct AXFailureTests {
  @Test(arguments: [
    (AXError.cannotComplete, true, false),
    (.invalidUIElement, false, true),
    (.failure, false, false),
    (.illegalArgument, false, false),
    (.attributeUnsupported, false, false),
    (.notificationUnsupported, false, false),
  ])
  func failuresAreTimeoutsGoneElementsOrNeither(_ code: AXError, isTimeout: Bool, isGone: Bool) {
    #expect(AXFailure(code: code).isTimeout == isTimeout)
    #expect(AXFailure(code: code).isGone == isGone)
  }
}

struct ReadThrottleTests {
  private let first = WindowID(rawValue: 1)
  private let second = WindowID(rawValue: 2)

  @Test func unreadWindowsAreDue() {
    let split = ReadThrottle(interval: 8_000_000).split([first, second], at: 5)
    #expect(split == ReadThrottle.Split(due: [first, second], deferred: [], deadline: nil))
  }

  @Test func recentReadsWaitForTheInterval() {
    var throttle = ReadThrottle(interval: 8_000_000)
    throttle.noteRead(first, at: 1_000_000)
    throttle.noteRead(second, at: 3_000_000)
    #expect(
      throttle.split([first, second], at: 5_000_000)
        == ReadThrottle.Split(due: [], deferred: [first, second], deadline: 9_000_000))
    #expect(
      throttle.split([first, second], at: 9_000_000)
        == ReadThrottle.Split(due: [first], deferred: [second], deadline: 11_000_000))
    throttle.forget(second)
    #expect(throttle.split([second], at: 9_000_000).due == [second])
  }
}

struct BackoffTests {
  @Test(arguments: [(0, 0.02), (0.2, 0.02), (0.5, 0.05), (10, 1)])
  func startingAppsAreRetriedWithinATenthOfTheWait(elapsed: Double, delay: Double) {
    #expect(Backoff.delay(afterStartingFor: elapsed) == delay)
  }

  @Test func appsThatNeverStartAreGivenUpAfterAMinute() {
    var elapsed = 0.0
    var attempts = 0
    while attempts < 1000, let delay = Backoff.delay(afterStartingFor: elapsed) {
      elapsed += delay
      attempts += 1
    }
    #expect(elapsed >= 60)
    #expect(elapsed < 66)
    #expect(attempts < 100)
  }
}

struct ResponsivenessTests {
  @Test func timeoutsStartProbingOnce() {
    var state = Responsiveness()
    #expect(state.isResponsive)
    #expect(state.probeDelay == nil)
    let started = state.noteTimeout()
    let restarted = state.noteTimeout()
    #expect(started)
    #expect(!restarted)
    #expect(state.probeDelay == 0.02)
  }

  @Test func quickProbesComeFirstThenOnesHalfASecondApart() {
    var state = Responsiveness()
    #expect(!state.probesQuickly)
    _ = state.noteTimeout()
    var quickDelays: [Double] = []
    while state.probesQuickly, quickDelays.count < 100 {
      quickDelays.append(state.probeDelay ?? 0)
      state.noteProbeTimedOut()
    }
    var delays: [Double] = []
    for _ in 0..<7 {
      delays.append(state.probeDelay ?? 0)
      state.noteProbeTimedOut()
    }
    #expect(quickDelays == Array(repeating: 0.02, count: 16))
    #expect(delays == Array(repeating: 0.5, count: 7))
    #expect(!state.probesQuickly)
    state.noteResponded()
    #expect(state.isResponsive)
    #expect(state.probeDelay == nil)
  }

  @Test func notificationsCountOnlyWhileUnresponsive() {
    var state = Responsiveness()
    state.noteNotification()
    let whileResponsive = state.takeNotificationWhileUnresponsive()
    _ = state.noteTimeout()
    state.noteNotification()
    let first = state.takeNotificationWhileUnresponsive()
    let second = state.takeNotificationWhileUnresponsive()
    #expect(!whileResponsive)
    #expect(first)
    #expect(!second)
  }

  @Test func heardNotificationsLastUntilTheAppResponds() {
    var state = Responsiveness()
    _ = state.noteTimeout()
    state.noteNotification()
    state.noteProbeTimedOut()
    let afterFailedProbe = state.takeNotificationWhileUnresponsive()
    state.noteNotification()
    state.noteResponded()
    _ = state.noteTimeout()
    let afterRecovery = state.takeNotificationWhileUnresponsive()
    #expect(afterFailedProbe)
    #expect(!afterRecovery)
  }
}
