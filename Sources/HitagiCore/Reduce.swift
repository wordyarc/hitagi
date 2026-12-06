public enum Event: Hashable, Sendable, Codable {
  case appLaunched(App)
  case appTerminated(ProcessID)
  case appHiddenChanged(ProcessID, isHidden: Bool)
  case appResponsivenessChanged(ProcessID, isResponsive: Bool)
  case appSnapshot(ProcessID, [WindowInfo])
  case windowCreated(WindowInfo)
  case windowDestroyed(WindowID)
  case windowFrameObserved(WindowID, Rect, afterRevision: Revision)
  case windowMinimizedChanged(WindowID, isMinimized: Bool)
  case windowNativeFullscreenChanged(WindowID, isFullscreen: Bool)
  case windowTitleChanged(WindowID, String)
  case focusObserved(ProcessID, WindowID?, afterRevision: Revision)
  case monitorsChanged([Monitor])
  case sessionChanged(isActive: Bool)
  case accessibilityChanged(isGranted: Bool)
  case secureInputChanged(isEnabled: Bool)
  case mouseButtonChanged(isPressed: Bool, location: Point)
  case hotkeyPressed(Hotkey)
  case command(CommandRequest)
  case configLoaded(Config, errors: [String] = [])
  case configFailed(String)
  case sessionRestored(SavedSession)
  case terminationRequested
}

public enum Effect: Hashable, Sendable {
  case place(WindowID, ProcessID, Placement, Revision)
  case focus(WindowID, ProcessID, Revision)
  case releaseFocus(Revision)
  case close(WindowID, ProcessID)
  case requestSnapshot(ProcessID)
  case registerHotkeys([Hotkey])
  case hotkeyFailed(Hotkey, String)
  case spawn(String)
  case reloadConfig
  case reply(RequestID, CommandResult)
  case configReloaded(errors: [String])
}

public enum StateChange: Hashable, Sendable {
  case workspaceFocused(WorkspaceName)
  case windowFocused(WindowID?)
  case modeChanged(String)
  case enabledChanged(Bool)
  case configReloaded(errors: [String])
}

public func reduce(_ state: inout CoreState, _ event: Event) -> [Effect] {
  reduce(&state, [event])
}

public func reduce(_ state: inout CoreState, _ events: [Event]) -> [Effect] {
  var effects: [Effect] = []
  var isReconciled = true
  for event in Event.deferringFocusObservations(events) {
    if !isReconciled, event.readsRequests {
      effects += state.reconcile()
    }
    state.revision = state.revision.next()
    state.handle(event, effects: &effects)
    state.arrangeLayouts()
    state.collectGarbage()
    isReconciled = false
  }
  if !isReconciled {
    effects += state.reconcile()
  }
  return coalesce(effects).filter { effect in
    guard case .place(let id, _, _, _) = effect else { return true }
    return state.windows[id] != nil
  }
}

extension Event {
  static func deferringFocusObservations(_ events: [Event]) -> [Event] {
    guard let last = events.lastIndex(where: \.isDeparture) else { return events }
    let head = events[...last]
    return head.filter { !$0.isFocusObservation } + head.filter(\.isFocusObservation)
      + events[(last + 1)...]
  }

  fileprivate var readsRequests: Bool {
    switch self {
    case .windowFrameObserved, .focusObserved, .mouseButtonChanged: true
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

public func coalesce(_ effects: [Effect]) -> [Effect] {
  var closed: Set<WindowID> = []
  var lastPlacement: [WindowID: Int] = [:]
  var lastFocus: Int?
  var lastHotkeys: Int?
  for (index, effect) in effects.enumerated() {
    switch effect {
    case .place(let window, _, _, _): lastPlacement[window] = index
    case .close(let window, _): closed.insert(window)
    case .focus, .releaseFocus: lastFocus = index
    case .registerHotkeys: lastHotkeys = index
    default: break
    }
  }
  var shown: [Effect] = []
  var focused: [Effect] = []
  var hidden: [Effect] = []
  var rest: [Effect] = []
  var snapshots: Set<ProcessID> = []
  var reloads = false
  for (index, effect) in effects.enumerated() {
    switch effect {
    case .place(let window, _, let placement, _):
      guard lastPlacement[window] == index, !closed.contains(window) else { continue }
      if case .frame = placement { shown.append(effect) } else { hidden.append(effect) }
    case .focus, .releaseFocus:
      if index == lastFocus { focused.append(effect) }
    case .registerHotkeys:
      if index == lastHotkeys { rest.append(effect) }
    case .requestSnapshot(let pid):
      if snapshots.insert(pid).inserted { rest.append(effect) }
    case .reloadConfig:
      if !reloads { rest.append(effect) }
      reloads = true
    default:
      rest.append(effect)
    }
  }
  return shown + focused + hidden + rest
}
