public enum Key: String, CaseIterable, Hashable, Sendable, Codable {
  case a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z
  case digit0 = "0"
  case digit1 = "1"
  case digit2 = "2"
  case digit3 = "3"
  case digit4 = "4"
  case digit5 = "5"
  case digit6 = "6"
  case digit7 = "7"
  case digit8 = "8"
  case digit9 = "9"
  case keypad0, keypad1, keypad2, keypad3, keypad4, keypad5, keypad6, keypad7, keypad8, keypad9
  case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, f13, f14, f15, f16, f17, f18, f19, f20
  case minus, equal, leftSquareBracket, rightSquareBracket, backslash, semicolon, quote, comma
  case period, slash, backtick
  case tab, space, enter, escape, backspace, forwardDelete
  case left, right, up, down, home, end, pageUp, pageDown

  public init?(name: String) {
    guard let key = Self.names[name.lowercased()] else { return nil }
    self = key
  }

  private static let names: [String: Key] = Dictionary(
    uniqueKeysWithValues: allCases.map { ($0.rawValue.lowercased(), $0) }
      + [("esc", .escape), ("return", .enter)]
  )
}

public enum HotkeyParseError: Error, Hashable, Sendable, CustomStringConvertible {
  case missingKey(String)
  case unknownModifier(String, in: String)
  case repeatedModifier(String, in: String)
  case unknownKey(String, in: String)

  public var description: String {
    switch self {
    case .missingKey(let hotkey): "Hotkey '\(hotkey)' has no key"
    case .unknownModifier(let name, let hotkey): "Unknown modifier '\(name)' in hotkey '\(hotkey)'"
    case .repeatedModifier(let name, let hotkey):
      "Modifier '\(name)' is repeated in hotkey '\(hotkey)'"
    case .unknownKey(let name, let hotkey): "Unknown key '\(name)' in hotkey '\(hotkey)'"
    }
  }
}

extension Hotkey: CustomStringConvertible {
  private static let modifierNames: [(name: String, modifier: Modifiers)] = [
    ("ctrl", .control), ("alt", .option), ("shift", .shift), ("cmd", .command),
  ]

  public init(parsing text: String) throws(HotkeyParseError) {
    let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    guard let keyName = parts.last, !keyName.isEmpty else { throw .missingKey(text) }
    var modifiers: Modifiers = []
    for name in parts.dropLast() {
      let lowercased = name.lowercased()
      guard
        let modifier = lowercased == "opt"
          ? .option : Self.modifierNames.first(where: { $0.name == lowercased })?.modifier
      else { throw .unknownModifier(name, in: text) }
      guard modifiers.insert(modifier).inserted else { throw .repeatedModifier(name, in: text) }
    }
    guard let key = Key(name: keyName) else { throw .unknownKey(keyName, in: text) }
    self.init(modifiers, key)
  }

  public var description: String {
    let names = Self.modifierNames.filter { modifiers.contains($0.modifier) }.map(\.name)
    return (names + [key.rawValue]).joined(separator: "-")
  }
}
