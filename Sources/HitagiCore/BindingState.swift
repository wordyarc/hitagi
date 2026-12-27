public struct BindingState: Hashable, Sendable {
  public let mode: ModeName
  public let isEnabled: Bool

  public init(mode: ModeName, isEnabled: Bool) {
    self.mode = mode
    self.isEnabled = isEnabled
  }

  public func bindings(in config: Config, secureInput: Bool) -> [Keybinding] {
    let bindings = config.bindings(in: mode)
    let active = isEnabled ? bindings : bindings.filter { $0.commands.contains(where: \.isEnable) }
    guard secureInput else { return active }
    let taken = Set(active.map(\.hotkey))
    return active
      + active.compactMap { binding in
        guard binding.hotkey.modifiers.isDisjoint(with: [.control, .command]) else { return nil }
        let copy = Hotkey(binding.hotkey.modifiers.union(.control), binding.hotkey.key)
        return taken.contains(copy) ? nil : Keybinding(copy, binding.commands)
      }
  }

  public func afterPressing(_ binding: Keybinding, in config: Config) -> Self {
    var mode = mode
    var enabled = isEnabled
    for command in binding.commands {
      switch command {
      case .mode(let name) where config.modes.contains(where: { $0.name == name }):
        mode = name
      case .enable(let toggle):
        enabled = toggle.resolve(enabled)
      default: break
      }
    }
    return Self(mode: mode, isEnabled: enabled)
  }
}
