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
    FrameWrite.plan(from: known, to: target, display: display)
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

  @Test func movingAcrossDisplaysResizesOnBothSides() {
    let target = Rect(x: 1200, y: 20, width: 300, height: 300)
    #expect(
      plan(from: Rect(x: 10, y: 10, width: 500, height: 400), to: target)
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

struct TrackedWindowTests {
  private let corner = Point(x: 999, y: 599)
  private let size = Size(width: 400, height: 300)

  private func window(at origin: Point, hiddenAt: Point? = nil) -> TrackedWindow<Void> {
    TrackedWindow(
      element: (), frame: Rect(origin: origin, size: size), isMinimized: false,
      isFullscreen: false, hiddenAt: hiddenAt)
  }

  @Test func aWindowAlreadyInTheCornerIsNotMovedAgain() {
    #expect(window(at: Point(x: 999.5, y: 598.5)).isHidden(at: corner))
    #expect(!window(at: Point(x: 10, y: 10)).isHidden(at: corner))
  }

  @Test func aHiddenWindowTheSystemPushedBackUpStaysHidden() {
    let clamped = window(at: Point(x: 999, y: 380), hiddenAt: corner)
    #expect(clamped.isHidden(at: corner))
    #expect(!clamped.isHidden(at: Point(x: -399, y: 599)))
    #expect(!window(at: Point(x: 999, y: 380)).isHidden(at: corner))
    #expect(!window(at: Point(x: 500, y: 380), hiddenAt: corner).isHidden(at: corner))
  }

  @Test func onlyTheSystemClampingAHiddenWindowGoesUnreported() {
    let hidden = window(at: corner, hiddenAt: corner)
    #expect(hidden.isClampedWhileHidden(Rect(origin: Point(x: 999, y: 380), size: size)))
    #expect(!hidden.isClampedWhileHidden(Rect(origin: Point(x: 700, y: 380), size: size)))
    #expect(
      !hidden.isClampedWhileHidden(
        Rect(origin: Point(x: 999, y: 380), size: Size(width: 500, height: 300))))
    #expect(
      !window(at: corner).isClampedWhileHidden(Rect(origin: Point(x: 999, y: 380), size: size)))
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

struct FrameReadThrottleTests {
  private let first = WindowID(rawValue: 1)
  private let second = WindowID(rawValue: 2)

  @Test func unreadWindowsAreDue() {
    let split = FrameReadThrottle().split([first, second], at: 5)
    #expect(split == FrameReadThrottle.Split(due: [first, second], deferred: [], deadline: nil))
  }

  @Test func recentReadsWaitForTheInterval() {
    var throttle = FrameReadThrottle()
    throttle.noteRead(first, at: 1_000_000)
    throttle.noteRead(second, at: 3_000_000)
    #expect(
      throttle.split([first, second], at: 5_000_000)
        == FrameReadThrottle.Split(due: [], deferred: [first, second], deadline: 9_000_000))
    #expect(
      throttle.split([first, second], at: 9_000_000)
        == FrameReadThrottle.Split(due: [first], deferred: [second], deadline: 11_000_000))
    throttle.forget(second)
    #expect(throttle.split([second], at: 9_000_000).due == [second])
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
    #expect(state.probeDelay == 0.5)
  }

  @Test func probesBackOffUpToEightSeconds() {
    var state = Responsiveness()
    _ = state.noteTimeout()
    var delays: [Double] = []
    for _ in 0..<7 {
      delays.append(state.probeDelay ?? 0)
      state.noteProbeTimedOut()
    }
    #expect(delays == [0.5, 1, 2, 4, 8, 8, 8])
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
