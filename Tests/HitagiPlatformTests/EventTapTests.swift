import CoreGraphics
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

private func settle(_ input: isolated HotkeyInput) {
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
struct EventTapTests {
  private let inbox = EventInbox()
  private let latency = LatencyMonitor()
  private let first = TestTap()
  private let factory = TapFactory()
  private let input: HotkeyInput

  init() async {
    var state = CoreState(config: .default)
    _ = reduce(&state, .configLoaded(.default))
    inbox.install(InputBindings(state), completing: 0)
    input = HotkeyInput(inbox: inbox, carbon: HotkeyCenter(), latency: latency) { [factory] _, _ in
      factory.makeTap()
    }
    factory.next.withLock { $0 = first }
    input.configure(useTap: true)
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
    await input.tapDisabled(by: reason)
    #expect(first.isEnabled)
    #expect(inbox.carbonKeys.isEmpty)
    #expect(recoveries == 1)
    input.check()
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
    input.check()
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
    await input.tapDisabled(by: .tapDisabledByTimeout)
    let key = Hotkey(.option, .digit2)
    #expect(inbox.carbonKeys.contains(key))
    #expect(!inbox.press(key, from: .tap, delay: 0))
    #expect(inbox.press(key, from: .carbon, delay: 0))
    let broken = TestTap()
    broken.state.withLock { $0.canEnable = false }
    factory.next.withLock { $0 = broken }
    input.check()
    await settle(input)
    #expect(broken.state.withLock { $0.invalidations } == 1)
    #expect(recoveries == 0)
    factory.next.withLock { $0 = TestTap() }
    input.check()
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
    await input.tapDisabled(by: .tapDisabledByTimeout)
    input.configure(useTap: false)
    let replacement = TestTap()
    factory.next.withLock { $0 = replacement }
    input.check()
    await input.tapDisabled(by: .tapDisabledByTimeout)
    #expect(!replacement.isEnabled)
    #expect(!inbox.carbonKeys.isEmpty)
    input.configure(useTap: true)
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
    await input.tapDisabled(by: .tapDisabledByTimeout)
    #expect(recoveries == 1)
    let fresh = uptimeNanoseconds()
    #expect(await input.acceptsEvent(sentAt: fresh, now: fresh + 1))
    await stop()
  }
}
