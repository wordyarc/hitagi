import CoreGraphics
import Foundation
import HitagiConfig
import HitagiCore
import Synchronization
import Testing

@testable import HitagiPlatform

private final class TestTap: EventTap, Sendable {
  struct State {
    var enabled = false
    var canEnable = true
    var attempts = 0
    var invalidations = 0
  }

  let state = Mutex(State())

  var isEnabled: Bool { state.withLock { $0.enabled } }

  func enable() {
    state.withLock {
      $0.attempts += 1
      $0.enabled = $0.canEnable
    }
  }

  func invalidate() {
    state.withLock {
      $0.enabled = false
      $0.invalidations += 1
    }
  }
}

private func settle(_ input: isolated InputMonitor) {
  input.preconditionIsolated()
}

private final class TapFactory: Sendable {
  let next = Mutex<TestTap?>(nil)

  func makeTap() -> TestTap? {
    next.withLock { tap in
      defer { tap = nil }
      return tap
    }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MouseInputTests {
  private let inbox = EventInbox()
  private let factory = TapFactory()
  private let tap = TestTap()
  private let down = Point(x: -300.5, y: 44.25)
  private let up = Point(x: 90, y: -205)

  private func observeOnly() -> InputMonitor {
    InputMonitor(
      inbox: inbox, carbon: nil, latency: LatencyRecorder(),
      makeMouseTap: { [factory] _, _ in factory.makeTap() },
      makeKeyboardTap: { _, _ in
        Issue.record("Unexpected keyboard tap in observe-only mode")
        return nil
      })
  }

  private func stop(_ input: InputMonitor) async {
    await withCheckedContinuation { continuation in
      input.stop { continuation.resume() }
    }
  }

  private func expectClick() {
    let messages = inbox.take()
    #expect(messages.count == 2)
    guard case .event(.mouseButtonChanged(true, let start)) = messages.first,
      case .event(.mouseButtonChanged(false, let end)) = messages.last
    else {
      Issue.record("Expected a press and a release")
      return
    }
    #expect(start == down)
    #expect(end == up)
  }

  @Test func observationUsesEventCoordinatesAndIgnoresLocalClicks() async {
    factory.next.withLock { $0 = tap }
    let input = observeOnly()
    input.startMouse { _ in Issue.record("Unexpected fallback") }
    input.configure(useKeyboardTap: true)
    input.checkTaps()
    await settle(input)
    #expect(tap.isEnabled)
    let ownPID = Int64(getpid())
    await input.mouseFromTap(.leftMouseDown, location: down, target: ownPID)
    await input.mouseFromTap(.leftMouseUp, location: up, target: ownPID)
    await input.mouseFromTap(.rightMouseDown, location: down, target: 0)
    await input.mouseFromTap(.leftMouseDown, location: down, target: 0)
    await input.mouseFromTap(.leftMouseDragged, location: down, target: 0)
    await input.mouseFromTap(.leftMouseUp, location: up, target: 0)
    expectClick()
    await stop(input)
    #expect(!tap.isEnabled)
  }

  @Test func mouseSurvivesSwitchingTheKeyboardToCarbon() async {
    let keyboard = TestTap()
    let input = InputMonitor(
      inbox: inbox, carbon: CarbonHotkeys(), latency: LatencyRecorder(),
      makeMouseTap: { [tap] _, _ in tap }, makeKeyboardTap: { _, _ in keyboard })
    input.configure(useKeyboardTap: true)
    input.startMouse { _ in Issue.record("Unexpected fallback") }
    await settle(input)
    #expect(keyboard.isEnabled && tap.isEnabled)
    await input.mouseFromTap(.leftMouseDown, location: down, target: 0)
    input.configure(useKeyboardTap: false)
    await input.mouseFromTap(.leftMouseUp, location: up, target: 0)
    #expect(!keyboard.isEnabled && tap.isEnabled)
    expectClick()
    await stop(input)
  }

  @Test func fallbackHandsOffAnOngoingDragWithoutDuplicateEvents() async {
    let input = observeOnly()
    var changes: [Bool] = []
    input.startMouse { changes.append($0) }
    await settle(input)
    await input.mouseFromTap(.leftMouseDown, location: up, target: 0)
    input.mouseFromAppKit(isPressed: true, location: down)
    await settle(input)
    factory.next.withLock { $0 = tap }
    await input.checkMouseTap { nil }
    input.mouseFromAppKit(isPressed: false, location: down)
    await input.mouseFromTap(.leftMouseUp, location: up, target: 0)
    expectClick()
    await stop(input)
    #expect(changes == [true, false])
  }

  @Test func aMissingReleaseIsRecoveredOnlyOnce() async {
    factory.next.withLock { $0 = tap }
    let input = observeOnly()
    input.startMouse { _ in Issue.record("Unexpected fallback") }
    await input.mouseFromTap(.leftMouseDown, location: down, target: 0)
    tap.state.withLock { $0.enabled = false }
    await input.checkMouseTap { [up] in up }
    #expect(tap.isEnabled)
    await input.mouseFromTap(.leftMouseUp, location: down, target: 0)
    expectClick()
    await stop(input)
  }

  @Test func lostPortFallsBackUntilAnotherCanBeCreated() async {
    factory.next.withLock { $0 = tap }
    let input = observeOnly()
    var changes: [Bool] = []
    input.startMouse { changes.append($0) }
    await input.mouseFromTap(.leftMouseDown, location: down, target: 0)
    tap.state.withLock {
      $0.enabled = false
      $0.canEnable = false
    }
    await input.checkMouseTap { nil }
    #expect(tap.state.withLock { $0.invalidations } == 1)
    input.mouseFromAppKit(isPressed: false, location: up)
    await settle(input)
    expectClick()
    let replacement = TestTap()
    factory.next.withLock { $0 = replacement }
    input.checkTaps()
    await settle(input)
    #expect(replacement.isEnabled)
    await stop(input)
    #expect(changes == [true, false])
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EventTapTests {
  private let inbox = EventInbox()
  private let latency = LatencyRecorder()
  private let first = TestTap()
  private let factory = TapFactory()
  private let input: InputMonitor

  init() async {
    var state = CoreState(config: .default)
    _ = reduce(&state, .configLoaded(.default))
    inbox.install(InputBindings(state), completing: 0)
    input = InputMonitor(
      inbox: inbox, carbon: CarbonHotkeys(), latency: latency,
      makeKeyboardTap: { [factory] _, _ in
        factory.makeTap()
      })
    factory.next.withLock { $0 = first }
    input.configure(useKeyboardTap: true)
    await settle(input)
  }

  private var recoveries: Int {
    latency.summaries(resetting: false).first { $0.stage == .recover }?.count ?? 0
  }

  private func stop() async {
    await withCheckedContinuation { continuation in
      input.stop { continuation.resume() }
    }
  }

  @Test(arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
  func notificationReenablesTheTapImmediately(reason: CGEventType) async {
    #expect(recoveries == 0)
    first.state.withLock { $0.enabled = false }
    await input.keyboardTapDisabled(by: reason)
    #expect(first.isEnabled)
    #expect(inbox.carbonKeys.isEmpty)
    #expect(recoveries == 1)
    input.checkTaps()
    await settle(input)
    #expect(first.state.withLock { $0.attempts } == 2)
    #expect(recoveries == 1)
    await stop()
    #expect(first.state.withLock { $0.invalidations } == 1)
  }

  @Test func healthCheckReplacesAnUnusablePortWithoutWaitingForAnotherCheck() async {
    let replacement = TestTap()
    factory.next.withLock { $0 = replacement }
    first.state.withLock {
      $0.enabled = false
      $0.canEnable = false
    }
    input.checkTaps()
    await settle(input)
    #expect(first.state.withLock { $0.invalidations } == 1)
    #expect(replacement.isEnabled)
    #expect(inbox.carbonKeys.isEmpty)
    #expect(recoveries == 1)
    await stop()
    #expect(!replacement.isEnabled)
  }

  @Test func carbonTakesOverUntilARetrySucceeds() async {
    first.state.withLock {
      $0.enabled = false
      $0.canEnable = false
    }
    await input.keyboardTapDisabled(by: .tapDisabledByTimeout)
    let key = Hotkey(.option, .digit2)
    #expect(inbox.carbonKeys.contains(key))
    #expect(!inbox.press(key, from: .tap, delay: 0))
    #expect(inbox.press(key, from: .carbon, delay: 0))
    let broken = TestTap()
    broken.state.withLock { $0.canEnable = false }
    factory.next.withLock { $0 = broken }
    input.checkTaps()
    await settle(input)
    #expect(broken.state.withLock { $0.invalidations } == 1)
    #expect(recoveries == 0)
    factory.next.withLock { $0 = TestTap() }
    input.checkTaps()
    await settle(input)
    #expect(recoveries == 1)
    #expect(!inbox.press(key, from: .carbon, delay: 0))
    #expect(inbox.press(key, from: .tap, delay: 0))
    #expect(inbox.take().count == 2)
    await stop()
  }

  @Test func deliberatelyDisablingTheTapCancelsRecovery() async {
    first.state.withLock {
      $0.enabled = false
      $0.canEnable = false
    }
    await input.keyboardTapDisabled(by: .tapDisabledByTimeout)
    input.configure(useKeyboardTap: false)
    let replacement = TestTap()
    factory.next.withLock { $0 = replacement }
    input.checkTaps()
    await input.keyboardTapDisabled(by: .tapDisabledByTimeout)
    #expect(!replacement.isEnabled)
    #expect(!inbox.carbonKeys.isEmpty)
    input.configure(useKeyboardTap: true)
    await settle(input)
    #expect(replacement.isEnabled)
    #expect(recoveries == 0)
    await stop()
  }

  @Test func aTimedOutCallbackCannotTriggerALateCommandEvenIfThePortStillLooksEnabled() async {
    let sent = uptimeNanoseconds()
    #expect(await input.acceptsEvent(sentAt: sent, now: sent + 499_999_999))
    #expect(await !input.acceptsEvent(sentAt: sent, now: sent + 500_000_000))
    await settle(input)
    #expect(recoveries == 0)
    first.state.withLock { $0.enabled = false }
    #expect(await !input.acceptsEvent(sentAt: sent, now: sent + 1_500_000_000))
    await settle(input)
    #expect(first.isEnabled)
    #expect(await !input.acceptsEvent(sentAt: sent, now: sent + 1))
    await input.keyboardTapDisabled(by: .tapDisabledByTimeout)
    #expect(recoveries == 1)
    let fresh = uptimeNanoseconds()
    #expect(await input.acceptsEvent(sentAt: fresh, now: fresh + 1))
    await stop()
  }
}
