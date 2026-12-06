public enum Effect: Hashable, Sendable {
  case app(ProcessID, AppEffect)
  case releaseFocus(Revision)
  case registerHotkeys([Hotkey])
  case hotkeyFailed(Hotkey, CommandError)
  case spawn(String)
  case reloadConfig
  case configReloaded(errors: [ConfigError])
  case reply(RequestID, CommandResult)
}

public enum AppEffect: Hashable, Sendable {
  case place(WindowID, Placement, Revision)
  case focus(WindowID, Revision)
  case close(WindowID)
  case snapshot
}

public func coalesce(_ effects: [Effect]) -> [Effect] {
  var closed: Set<WindowID> = []
  var lastPlacement: [WindowID: Int] = [:]
  var lastFocus: Int?
  var lastHotkeys: Int?
  var lastReload: Int?
  for (index, effect) in effects.enumerated() {
    switch effect {
    case .app(_, .place(let window, _, _)): lastPlacement[window] = index
    case .app(_, .close(let window)): closed.insert(window)
    case .app(_, .focus), .releaseFocus: lastFocus = index
    case .registerHotkeys: lastHotkeys = index
    case .configReloaded: lastReload = index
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
    case .app(_, .place(let window, let placement, _)):
      guard lastPlacement[window] == index, !closed.contains(window) else { continue }
      if case .frame = placement { shown.append(effect) } else { hidden.append(effect) }
    case .app(_, .focus), .releaseFocus:
      if index == lastFocus { focused.append(effect) }
    case .registerHotkeys:
      if index == lastHotkeys { rest.append(effect) }
    case .configReloaded:
      if index == lastReload { rest.append(effect) }
    case .app(let pid, .snapshot):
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
