import CoreGraphics
import Foundation
import HitagiCore

struct KeyCapture {
  private var captured: [Key: Modifiers] = [:]

  mutating func keyDown(
    _ hotkey: Hotkey, repeating: Bool, accept: (Hotkey) -> Bool
  ) -> Bool {
    if repeating {
      guard let modifiers = captured[hotkey.key] else { return false }
      if hotkey.modifiers == modifiers { _ = accept(hotkey) }
      return true
    }
    let matched = accept(hotkey)
    captured[hotkey.key] = matched ? hotkey.modifiers : nil
    return matched
  }

  mutating func keyUp(_ key: Key) -> Bool {
    captured.removeValue(forKey: key) != nil
  }
}

actor HotkeyInput {
  typealias MakeTap =
    @Sendable (@escaping CGEventTapCallBack, UnsafeMutableRawPointer) -> (any EventTap)?

  private static let maximumEventAge: UInt64 = 500_000_000

  private nonisolated let executor = RunLoopExecutor(name: "hitagi.input")
  private let inbox: EventInbox
  private let carbon: HotkeyCenter
  private let latency: LatencyMonitor
  private let makeTap: MakeTap
  private var tap: (any EventTap)?
  private var failureDetectedAt: UInt64?
  private var recoveredAt: UInt64 = 0
  private var capture = KeyCapture()
  private var wantsTap = false
  private var sourceInUse: HotkeySource?
  private var isStopped = false

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  init(
    inbox: EventInbox, carbon: HotkeyCenter, latency: LatencyMonitor,
    makeTap: @escaping MakeTap = { SessionEventTap(callback: $0, context: $1) }
  ) {
    self.inbox = inbox
    self.carbon = carbon
    self.latency = latency
    self.makeTap = makeTap
  }

  nonisolated func configure(useTap: Bool) {
    executor.perform { [self] in
      assumeIsolated { input in
        input.wantsTap = useTap
        input.reconcile(keysChanged: true)
      }
    }
  }

  nonisolated func check() {
    executor.perform { [weak self] in self?.assumeIsolated { $0.reconcile(keysChanged: false) } }
  }

  func tapDisabled(by reason: CGEventType) {
    guard let tap, !tap.isEnabled else { return }
    reconcile(keysChanged: false, disabled: reason)
  }

  func acceptsEvent(sentAt sent: UInt64, now: UInt64) -> Bool {
    guard tap != nil else { return false }
    guard sent > 0, sent < now else { return true }
    guard sent >= recoveredAt else { return false }
    if now - sent >= Self.maximumEventAge {
      capture = KeyCapture()
      check()
      return false
    }
    return true
  }

  nonisolated func stop(then completion: @escaping @Sendable () -> Void) {
    executor.perform { [self] in
      assumeIsolated { input in
        input.isStopped = true
        input.removeTap()
      }
      completion()
    }
    executor.stop()
  }

  private func reconcile(keysChanged: Bool, disabled: CGEventType? = nil) {
    guard !isStopped else { return }
    if wantsTap {
      ensureTap(disabled: disabled)
    } else {
      failureDetectedAt = nil
      removeTap()
    }
    let next: HotkeySource = tap == nil ? .carbon : .tap
    if sourceInUse != next {
      sourceInUse = next
      inbox.use(next)
      if next == .tap {
        Diagnostics.hotkeys.notice("Using the session event tap")
      } else if wantsTap {
        Diagnostics.hotkeys.notice("Session event tap unavailable, using Carbon")
      } else {
        Diagnostics.hotkeys.notice("Session event tap inactive, using Carbon")
      }
    } else if next == .tap || !keysChanged {
      return
    }
    DispatchQueue.main.async { [carbon, inbox] in carbon.register(inbox.carbonKeys) }
  }

  private func ensureTap(disabled: CGEventType?) {
    if let tap {
      guard disabled != nil || !tap.isEnabled else { return }
      failureDetectedAt = uptimeNanoseconds()
      capture = KeyCapture()
      let reason =
        switch disabled {
        case .tapDisabledByTimeout: "timeout"
        case .tapDisabledByUserInput: "user input"
        default: "failed health check"
        }
      Diagnostics.hotkeys.notice("Session event tap disabled: \(reason, privacy: .public)")
      tap.enable()
      if !tap.isEnabled { removeTap() }
    }
    if tap == nil {
      tap = makeTap(
        { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let input = Unmanaged<HotkeyInput>.fromOpaque(context).takeUnretainedValue()
          return input.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }, Unmanaged.passUnretained(self).toOpaque())
      tap?.enable()
      guard tap?.isEnabled == true else {
        removeTap()
        if failureDetectedAt == nil { failureDetectedAt = uptimeNanoseconds() }
        return
      }
    }
    if let start = failureDetectedAt {
      recoveredAt = uptimeNanoseconds()
      latency.record(.recover, recoveredAt - start)
      failureDetectedAt = nil
      Diagnostics.hotkeys.notice("Session event tap recovered")
    }
  }

  private func removeTap() {
    tap?.invalidate()
    tap = nil
    capture = KeyCapture()
  }

  private nonisolated func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      assumeIsolated { $0.tapDisabled(by: type) }
      return true
    }
    guard type == .keyDown || type == .keyUp else { return false }
    let now = uptimeNanoseconds()
    let sent = event.timestamp
    let code = UInt32(exactly: event.getIntegerValueField(.keyboardEventKeycode))
    let modifiers = KeyCodes.modifiers(for: event.flags)
    let repeating = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    return assumeIsolated { input in
      guard input.acceptsEvent(sentAt: sent, now: now), let code,
        let key = KeyCodes.byCode[code]
      else { return false }
      if type == .keyUp { return input.capture.keyUp(key) }
      let hotkey = Hotkey(modifiers, key)
      let inbox = input.inbox
      return input.capture.keyDown(hotkey, repeating: repeating) { key in
        let delay = sent > 0 && sent < now ? now - sent : 0
        return inbox.press(key, from: .tap, delay: delay, received: now)
      }
    }
  }
}
