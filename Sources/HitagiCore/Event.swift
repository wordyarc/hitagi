public enum Event: Hashable, Sendable, Codable {
  case appLaunched(App)
  case appTerminated(ProcessID)
  case appHiddenChanged(ProcessID, isHidden: Bool)
  case appResponsivenessChanged(ProcessID, isResponsive: Bool)
  case appSnapshot(ProcessID, [WindowInfo], unreadable: [WindowID] = [])
  case windowCreated(WindowInfo)
  case windowDestroyed(WindowID)
  case windowReplaced(WindowID, by: WindowInfo)
  case windowFrameObserved(WindowID, Rect, afterRevision: Revision)
  case windowStrayed(WindowID, afterRevision: Revision)
  case windowMinimizedChanged(WindowID, isMinimized: Bool)
  case windowNativeFullscreenChanged(WindowID, isFullscreen: Bool)
  case windowTitleChanged(WindowID, String)
  case focusObserved(ProcessID, WindowID?, main: WindowID? = nil, afterRevision: Revision)
  case monitorsChanging
  case monitorsChanged([Monitor])
  case sessionChanged(isActive: Bool)
  case accessibilityChanged(isGranted: Bool)
  case secureInputChanged(isEnabled: Bool)
  case mouseButtonChanged(isPressed: Bool, location: Point)
  case hotkeyPressed(Hotkey)
  case command(CommandRequest)
  case configLoaded(Config, errors: [ConfigError] = [])
  case configFailed(ConfigError)
  case sessionRestored(SavedSession)
  case terminationRequested
}

extension Event {
  static func deferringFocusObservations(_ events: [Event]) -> [Event] {
    guard let last = events.lastIndex(where: \.isDeparture) else { return events }
    let head = events[...last]
    return head.filter { !$0.isFocusObservation } + head.filter(\.isFocusObservation)
      + events[(last + 1)...]
  }

  var readsRequests: Bool {
    switch self {
    case .windowFrameObserved, .windowStrayed, .focusObserved, .mouseButtonChanged: true
    default: false
    }
  }

  private var isDeparture: Bool {
    switch self {
    case .appTerminated, .appHiddenChanged(_, isHidden: true): true
    default: false
    }
  }

  private var isFocusObservation: Bool {
    if case .focusObserved = self { true } else { false }
  }
}
