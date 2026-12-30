import Carbon.HIToolbox
import HitagiCore

private let hotkeySignature: OSType = 0x6869_7461

@MainActor
final class CarbonHotkeys {
  private struct Registration {
    let id: UInt32
    let reference: EventHotKeyRef
  }

  private var onPress: (@MainActor (Hotkey, UInt64) -> Void)?
  private var handler: EventHandlerRef?
  private var registrations: [Hotkey: Registration] = [:]
  private var hotkeysByID: [UInt32: Hotkey] = [:]
  private var nextID: UInt32 = 1

  func start(onPress: @escaping @MainActor (Hotkey, UInt64) -> Void) {
    self.onPress = onPress
  }

  func register(_ hotkeys: [Hotkey]) {
    let wanted = Set(hotkeys)
    for (hotkey, registration) in registrations where !wanted.contains(hotkey) {
      unregister(hotkey, registration)
    }
    guard onPress != nil, !wanted.isEmpty, installHandler() else { return }
    for hotkey in hotkeys where registrations[hotkey] == nil {
      let id = nextID
      nextID &+= 1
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
      registrations[hotkey] = Registration(id: id, reference: reference)
      hotkeysByID[id] = hotkey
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
    for (hotkey, registration) in registrations {
      unregister(hotkey, registration)
    }
  }

  private func unregister(_ hotkey: Hotkey, _ registration: Registration) {
    UnregisterEventHotKey(registration.reference)
    registrations[hotkey] = nil
    hotkeysByID[registration.id] = nil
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
        let hotkeys = Unmanaged<CarbonHotkeys>.fromOpaque(context).takeUnretainedValue()
        let registration = id.id
        MainActor.assumeIsolated {
          hotkeys.fire(registration, delay: UInt64(delay * 1_000_000_000))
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
    guard let hotkey = hotkeysByID[id] else { return }
    onPress?(hotkey, delay)
  }
}
