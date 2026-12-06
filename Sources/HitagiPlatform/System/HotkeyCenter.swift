import Carbon.HIToolbox
import HitagiCore

private let hotkeySignature: OSType = 0x6869_7461

@MainActor
final class HotkeyCenter {
  private struct Registration {
    let reference: EventHotKeyRef
    let hotkey: Hotkey
  }

  private var onPress: (@MainActor (Hotkey, UInt64) -> Void)?
  private var handler: EventHandlerRef?
  private var registrations: [UInt32: Registration] = [:]

  func start(onPress: @escaping @MainActor (Hotkey, UInt64) -> Void) {
    self.onPress = onPress
  }

  func register(_ hotkeys: [Hotkey]) {
    unregisterAll()
    guard onPress != nil, !hotkeys.isEmpty, installHandler() else { return }
    var seen: Set<Hotkey> = []
    for hotkey in hotkeys where seen.insert(hotkey).inserted {
      let id = UInt32(registrations.count + 1)
      var reference: EventHotKeyRef?
      let status = RegisterEventHotKey(
        KeyCodes.code(for: hotkey.key),
        KeyCodes.carbonModifiers(hotkey.modifiers),
        EventHotKeyID(signature: hotkeySignature, id: id),
        GetEventDispatcherTarget(),
        0,
        &reference
      )
      guard status == noErr, let reference else {
        Diagnostics.hotkeys.error(
          "Cannot register '\(hotkey.description, privacy: .public)': OSStatus \(status)")
        continue
      }
      registrations[id] = Registration(reference: reference, hotkey: hotkey)
    }
  }

  func stop() {
    unregisterAll()
    if let handler {
      RemoveEventHandler(handler)
      self.handler = nil
    }
    onPress = nil
  }

  private func unregisterAll() {
    for registration in registrations.values {
      UnregisterEventHotKey(registration.reference)
    }
    registrations = [:]
  }

  private func installHandler() -> Bool {
    guard handler == nil else { return true }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let status = GetEventParameter(
          event,
          EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID),
          nil,
          MemoryLayout<EventHotKeyID>.size,
          nil,
          &id
        )
        guard status == noErr, id.signature == hotkeySignature else {
          return OSStatus(eventNotHandledErr)
        }
        let sent = GetEventTime(event)
        let delay = sent > 0 ? max(0, GetCurrentEventTime() - sent) : 0
        let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
        let registration = id.id
        MainActor.assumeIsolated {
          center.fire(registration, delay: UInt64(delay * 1_000_000_000))
        }
        return noErr
      },
      1,
      &spec,
      Unmanaged.passUnretained(self).toOpaque(),
      &handler
    )
    guard status == noErr else {
      Diagnostics.hotkeys.error("Cannot install the hotkey handler: OSStatus \(status)")
      return false
    }
    return true
  }

  private func fire(_ id: UInt32, delay: UInt64) {
    guard let registration = registrations[id] else { return }
    onPress?(registration.hotkey, delay)
  }
}
