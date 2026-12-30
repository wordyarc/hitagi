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

actor InputMonitor {
  typealias MakeTap =
    @Sendable (@escaping CGEventTapCallBack, UnsafeMutableRawPointer) -> (any EventTap)?

  private static let maximumEventAge: UInt64 = 500_000_000

  private nonisolated let executor = RunLoopExecutor(name: "hitagi.input")
  private let inbox: EventInbox
  private let carbon: CarbonHotkeys?
  private let latency: LatencyRecorder
  private let makeKeyboardTap: MakeTap
  private var keyboardTap: (any EventTap)?
  private var failureDetectedAt: UInt64?
  private var recoveredAt: UInt64 = 0
  private var capture = KeyCapture()
  private var wantsKeyboardTap = false
  private var sourceInUse: HotkeySource?
  private var isStopped = false
  private let makeMouseTap: MakeTap
  private var mouseTap: (any EventTap)?
  private var mouseFallback: (@MainActor @Sendable (Bool) -> Void)?
  private var usesMouseFallback = false
  private var isMouseDown = false

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  init(
    inbox: EventInbox, carbon: CarbonHotkeys?, latency: LatencyRecorder,
    makeMouseTap: @escaping MakeTap = { SessionEventTap(.mouse, callback: $0, context: $1) },
    makeKeyboardTap: @escaping MakeTap = { SessionEventTap(.keyboard, callback: $0, context: $1) }
  ) {
    self.inbox = inbox
    self.carbon = carbon
    self.latency = latency
    self.makeKeyboardTap = makeKeyboardTap
    self.makeMouseTap = makeMouseTap
  }

  nonisolated func configure(useKeyboardTap: Bool) {
    executor.perform { [self] in
      assumeIsolated { input in
        input.wantsKeyboardTap = useKeyboardTap
        input.reconcile(keysChanged: true)
      }
    }
  }

  nonisolated func checkTaps() {
    executor.perform { [weak self] in
      self?.assumeIsolated { input in
        input.reconcile(keysChanged: false)
        input.checkMouseTap()
      }
    }
  }

  func keyboardTapDisabled(by reason: CGEventType) {
    guard let keyboardTap, !keyboardTap.isEnabled else { return }
    reconcile(keysChanged: false, disabled: reason)
  }

  func acceptsEvent(sentAt sent: UInt64, now: UInt64) -> Bool {
    guard keyboardTap != nil else { return false }
    guard sent > 0, sent < now else { return true }
    guard sent >= recoveredAt else { return false }
    if now - sent >= Self.maximumEventAge {
      capture = KeyCapture()
      checkTaps()
      return false
    }
    return true
  }

  nonisolated func stop(then completion: @escaping @Sendable () -> Void) {
    executor.perform { [self] in
      assumeIsolated { input in
        input.isStopped = true
        input.removeKeyboardTap()
        input.mouseTap?.invalidate()
        input.mouseTap = nil
        input.mouseFallback = nil
      }
      completion()
    }
    executor.stop()
  }

  private func reconcile(keysChanged: Bool, disabled: CGEventType? = nil) {
    guard !isStopped, let carbon else { return }
    if wantsKeyboardTap {
      ensureKeyboardTap(disabled: disabled)
    } else {
      failureDetectedAt = nil
      removeKeyboardTap()
    }
    let next: HotkeySource = keyboardTap == nil ? .carbon : .tap
    if sourceInUse != next {
      sourceInUse = next
      inbox.acceptHotkeys(from: next)
      if next == .tap {
        Diagnostics.hotkeys.notice("Using the session event tap")
      } else if wantsKeyboardTap {
        Diagnostics.hotkeys.notice("Session event tap unavailable, using Carbon")
      } else {
        Diagnostics.hotkeys.notice("Session event tap inactive, using Carbon")
      }
    } else if next == .tap || !keysChanged {
      return
    }
    DispatchQueue.main.async { [carbon, inbox] in carbon.register(inbox.carbonKeys) }
  }

  private func ensureKeyboardTap(disabled: CGEventType?) {
    if let keyboardTap {
      guard disabled != nil || !keyboardTap.isEnabled else { return }
      failureDetectedAt = uptimeNanoseconds()
      capture = KeyCapture()
      let reason =
        switch disabled {
        case .tapDisabledByTimeout: "timeout"
        case .tapDisabledByUserInput: "user input"
        default: "failed health check"
        }
      Diagnostics.hotkeys.notice("Session event tap disabled: \(reason, privacy: .public)")
      keyboardTap.enable()
      if !keyboardTap.isEnabled { removeKeyboardTap() }
    }
    if keyboardTap == nil {
      keyboardTap = makeKeyboardTap(
        { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let input = Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue()
          return input.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }, Unmanaged.passUnretained(self).toOpaque())
      keyboardTap?.enable()
      guard keyboardTap?.isEnabled == true else {
        removeKeyboardTap()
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

  private func removeKeyboardTap() {
    keyboardTap?.invalidate()
    keyboardTap = nil
    capture = KeyCapture()
  }

  private nonisolated func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      assumeIsolated { $0.keyboardTapDisabled(by: type) }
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

extension InputMonitor {
  nonisolated func startMouse(fallback: @escaping @MainActor @Sendable (Bool) -> Void) {
    executor.perform { [self] in
      assumeIsolated { input in
        input.mouseFallback = fallback
        input.checkMouseTap()
      }
    }
  }

  nonisolated func mouseFromAppKit(isPressed: Bool, location: Point) {
    executor.perform { [weak self] in
      self?.assumeIsolated { input in
        guard input.usesMouseFallback else { return }
        input.mouseButtonChanged(isPressed: isPressed, location: location)
      }
    }
  }

  func checkMouseTap(
    releasedAt: @Sendable () -> Point? = {
      guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return nil }
      return CGEvent(source: nil).map { Point($0.location) }
    }
  ) {
    guard !isStopped, let mouseFallback else { return }
    if let mouseTap {
      guard !mouseTap.isEnabled else { return }
      mouseTap.enable()
      if !mouseTap.isEnabled {
        mouseTap.invalidate()
        self.mouseTap = nil
      }
    }
    if mouseTap == nil {
      mouseTap = makeMouseTap(
        { _, type, event, context in
          if let context {
            let input = Unmanaged<InputMonitor>.fromOpaque(context).takeUnretainedValue()
            input.observe(type, event)
          }
          return Unmanaged.passUnretained(event)
        }, Unmanaged.passUnretained(self).toOpaque())
      mouseTap?.enable()
      if mouseTap?.isEnabled == false {
        mouseTap?.invalidate()
        mouseTap = nil
      }
    }
    let fallback = mouseTap == nil
    if fallback != usesMouseFallback {
      usesMouseFallback = fallback
      DispatchQueue.main.async { mouseFallback(fallback) }
    }
    if isMouseDown, let location = releasedAt() {
      mouseButtonChanged(isPressed: false, location: location)
    }
  }

  private nonisolated func observe(_ type: CGEventType, _ event: CGEvent) {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      assumeIsolated { $0.checkMouseTap() }
      return
    }
    let target = event.getIntegerValueField(.eventTargetUnixProcessID)
    let location = Point(event.location)
    assumeIsolated { input in
      input.mouseFromTap(type, location: location, target: target)
    }
  }

  func mouseFromTap(_ type: CGEventType, location: Point, target: Int64) {
    guard mouseTap != nil, type == .leftMouseDown || type == .leftMouseUp,
      target != Int64(getpid()) || isMouseDown
    else { return }
    mouseButtonChanged(isPressed: type == .leftMouseDown, location: location)
  }

  private func mouseButtonChanged(isPressed: Bool, location: Point) {
    guard !isStopped, isMouseDown != isPressed else { return }
    isMouseDown = isPressed
    inbox.post(.mouseButtonChanged(isPressed: isPressed, location: location))
  }
}
