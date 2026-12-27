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
  private nonisolated let executor = RunLoopExecutor(name: "hitagi.input")
  private let mailbox: EventMailbox
  private let carbon: HotkeyCenter
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private var capture = KeyCapture()
  private var wantsTap = false
  private var sourceInUse: HotkeySource?
  private var isStopped = false

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  init(mailbox: EventMailbox, carbon: HotkeyCenter) {
    self.mailbox = mailbox
    self.carbon = carbon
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
    executor.perform { [self] in assumeIsolated { $0.reconcile(keysChanged: false) } }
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

  private func reconcile(keysChanged: Bool) {
    guard !isStopped else { return }
    if !wantsTap {
      removeTap()
    } else if let tap, CFMachPortIsValid(tap) {
      if !CGEvent.tapIsEnabled(tap: tap) {
        capture = KeyCapture()
        CGEvent.tapEnable(tap: tap, enable: true)
        if !CGEvent.tapIsEnabled(tap: tap) { removeTap() }
      }
    } else {
      removeTap()
      installTap()
    }
    let next: HotkeySource = tap == nil ? .carbon : .tap
    if sourceInUse != next {
      sourceInUse = next
      mailbox.use(next)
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
    DispatchQueue.main.async { [carbon, mailbox] in carbon.register(mailbox.carbonKeys) }
  }

  private func installTap() {
    let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, context in
          guard let context else { return Unmanaged.passUnretained(event) }
          let input = Unmanaged<HotkeyInput>.fromOpaque(context).takeUnretainedValue()
          return input.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        },
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      )
    else { return }
    guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
      CFMachPortInvalidate(port)
      return
    }
    self.tap = port
    self.source = source
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    if !CGEvent.tapIsEnabled(tap: port) { removeTap() }
  }

  private func removeTap() {
    if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
    if let tap { CFMachPortInvalidate(tap) }
    source = nil
    tap = nil
    capture = KeyCapture()
  }

  private nonisolated func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      assumeIsolated {
        $0.capture = KeyCapture()
        $0.reconcile(keysChanged: false)
      }
      return false
    }
    guard type == .keyDown || type == .keyUp,
      let code = UInt32(exactly: event.getIntegerValueField(.keyboardEventKeycode)),
      let key = KeyCodes.byCode[code]
    else { return false }
    if type == .keyUp { return assumeIsolated { $0.capture.keyUp(key) } }
    let hotkey = Hotkey(KeyCodes.modifiers(for: event.flags), key)
    let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let sent = event.timestamp
    return assumeIsolated { input in
      let mailbox = input.mailbox
      return input.capture.keyDown(hotkey, repeating: repeating) { key in
        let now = uptimeNanoseconds()
        let delay = sent > 0 && sent < now ? now - sent : 0
        return mailbox.press(key, from: .tap, delay: delay)
      }
    }
  }
}
