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

func coalesce(_ effects: [Effect]) -> [Effect] {
  var taken: Set<Effect.Slot> = []
  return effects.reversed().filter { effect in
    effect.slot.map { taken.insert($0).inserted } ?? true
  }.reversed()
}

extension Effect {
  fileprivate enum Slot: Hashable {
    case focus
    case hotkeys
    case reload
    case reloaded
    case snapshot(ProcessID)
  }

  fileprivate var slot: Slot? {
    switch self {
    case .app(_, .focus), .releaseFocus: .focus
    case .registerHotkeys: .hotkeys
    case .reloadConfig: .reload
    case .configReloaded: .reloaded
    case .app(let pid, .snapshot): .snapshot(pid)
    case .app(_, .place), .app(_, .close), .hotkeyFailed, .spawn, .reply: nil
    }
  }
}
