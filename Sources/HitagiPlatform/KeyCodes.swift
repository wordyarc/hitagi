import Carbon.HIToolbox
import HitagiCore

enum KeyCodes {
  static func code(for key: String) -> UInt32? {
    table[key.lowercased()].map(UInt32.init)
  }

  static func carbonModifiers(_ modifiers: Modifiers) -> UInt32 {
    var flags = 0
    if modifiers.contains(.command) { flags |= cmdKey }
    if modifiers.contains(.option) { flags |= optionKey }
    if modifiers.contains(.control) { flags |= controlKey }
    if modifiers.contains(.shift) { flags |= shiftKey }
    return UInt32(flags)
  }

  private static let table: [String: Int] = {
    let letters = [
      kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
      kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
      kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
      kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
    ]
    let digits = [
      kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6,
      kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
    let functionKeys = [
      kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
      kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    var table: [String: Int] = [
      "minus": kVK_ANSI_Minus,
      "equal": kVK_ANSI_Equal,
      "leftsquarebracket": kVK_ANSI_LeftBracket,
      "rightsquarebracket": kVK_ANSI_RightBracket,
      "backslash": kVK_ANSI_Backslash,
      "semicolon": kVK_ANSI_Semicolon,
      "quote": kVK_ANSI_Quote,
      "comma": kVK_ANSI_Comma,
      "period": kVK_ANSI_Period,
      "slash": kVK_ANSI_Slash,
      "backtick": kVK_ANSI_Grave,
      "tab": kVK_Tab,
      "space": kVK_Space,
      "enter": kVK_Return,
      "escape": kVK_Escape,
      "backspace": kVK_Delete,
      "delete": kVK_ForwardDelete,
      "left": kVK_LeftArrow,
      "right": kVK_RightArrow,
      "up": kVK_UpArrow,
      "down": kVK_DownArrow,
      "home": kVK_Home,
      "end": kVK_End,
      "pageup": kVK_PageUp,
      "pagedown": kVK_PageDown,
    ]
    for (index, code) in letters.enumerated() {
      table[String(UnicodeScalar(UInt8(ascii: "a") + UInt8(index)))] = code
    }
    for (index, code) in digits.enumerated() {
      table[String(index)] = code
      table["keypad\(index)"] =
        [
          kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
          kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9,
        ][index]
    }
    for (index, code) in functionKeys.enumerated() {
      table["f\(index + 1)"] = code
    }
    return table
  }()
}
