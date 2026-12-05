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
  case configLoaded(Config)
  case configFailed(String)
  case layoutRestored(SavedLayout)
  case terminationRequested
}

public enum Effect: Hashable, Sendable, Codable {
  case place(WindowID, ProcessID, Placement, Revision)
  case focus(WindowID, ProcessID, Revision)
  case releaseFocus(Revision)
  case flashFocus(Rect)
  case showStackBars([StackBar])
  case close(WindowID, ProcessID)
  case requestSnapshot(ProcessID)
  case registerHotkeys([Hotkey])
  case hotkeyFailed(Hotkey, String)
  case spawn(String)
  case reloadConfig
  case reply(RequestID, CommandResult)
  case broadcast(StateChange)
}

public enum StateChange: Hashable, Sendable, Codable {
  case workspaceFocused(String)
  case windowFocused(WindowID?)
  case modeChanged(String)
  case enabledChanged(Bool)
  case configReloaded(error: String?)
}

public func reduce(_ state: inout CoreState, _ event: Event) -> [Effect] {
  state.revision = state.revision.next()
  var effects: [Effect] = []
  state.handle(event, effects: &effects)
  state.collectGarbage()
  effects += state.reconcile()
  return coalesce(effects)
}

public func coalesce(_ effects: [Effect]) -> [Effect] {
  var closed: Set<WindowID> = []
  var lastPlacement: [WindowID: Int] = [:]
  var lastFocus: Int?
  var lastFlash: Int?
  var lastStackBars: Int?
  var lastHotkeys: Int?
  for (index, effect) in effects.enumerated() {
    switch effect {
    case .place(let window, _, _, _): lastPlacement[window] = index
    case .close(let window, _): closed.insert(window)
    case .focus, .releaseFocus: lastFocus = index
    case .flashFocus: lastFlash = index
    case .showStackBars: lastStackBars = index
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
    case .flashFocus:
      if index == lastFlash { rest.append(effect) }
    case .showStackBars:
      if index == lastStackBars { rest.append(effect) }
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
