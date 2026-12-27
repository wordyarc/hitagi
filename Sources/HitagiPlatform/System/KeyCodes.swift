import Carbon.HIToolbox
import CoreGraphics
import HitagiCore

enum KeyCodes {
  static let byCode = Dictionary(uniqueKeysWithValues: Key.allCases.map { (code(for: $0), $0) })

  static func code(for key: Key) -> UInt32 {
    UInt32(virtualKeyCode(for: key))
  }

  static func modifiers(for flags: CGEventFlags) -> Modifiers {
    var modifiers: Modifiers = []
    if flags.contains(.maskCommand) { modifiers.insert(.command) }
    if flags.contains(.maskAlternate) { modifiers.insert(.option) }
    if flags.contains(.maskControl) { modifiers.insert(.control) }
    if flags.contains(.maskShift) { modifiers.insert(.shift) }
    return modifiers
  }

  static func carbonModifiers(_ modifiers: Modifiers) -> UInt32 {
    var flags = 0
    if modifiers.contains(.command) { flags |= cmdKey }
    if modifiers.contains(.option) { flags |= optionKey }
    if modifiers.contains(.control) { flags |= controlKey }
    if modifiers.contains(.shift) { flags |= shiftKey }
    return UInt32(flags)
  }

  private static func virtualKeyCode(for key: Key) -> Int {
    switch key {
    case .a: kVK_ANSI_A
    case .b: kVK_ANSI_B
    case .c: kVK_ANSI_C
    case .d: kVK_ANSI_D
    case .e: kVK_ANSI_E
    case .f: kVK_ANSI_F
    case .g: kVK_ANSI_G
    case .h: kVK_ANSI_H
    case .i: kVK_ANSI_I
    case .j: kVK_ANSI_J
    case .k: kVK_ANSI_K
    case .l: kVK_ANSI_L
    case .m: kVK_ANSI_M
    case .n: kVK_ANSI_N
    case .o: kVK_ANSI_O
    case .p: kVK_ANSI_P
    case .q: kVK_ANSI_Q
    case .r: kVK_ANSI_R
    case .s: kVK_ANSI_S
    case .t: kVK_ANSI_T
    case .u: kVK_ANSI_U
    case .v: kVK_ANSI_V
    case .w: kVK_ANSI_W
    case .x: kVK_ANSI_X
    case .y: kVK_ANSI_Y
    case .z: kVK_ANSI_Z
    case .digit0: kVK_ANSI_0
    case .digit1: kVK_ANSI_1
    case .digit2: kVK_ANSI_2
    case .digit3: kVK_ANSI_3
    case .digit4: kVK_ANSI_4
    case .digit5: kVK_ANSI_5
    case .digit6: kVK_ANSI_6
    case .digit7: kVK_ANSI_7
    case .digit8: kVK_ANSI_8
    case .digit9: kVK_ANSI_9
    case .keypad0: kVK_ANSI_Keypad0
    case .keypad1: kVK_ANSI_Keypad1
    case .keypad2: kVK_ANSI_Keypad2
    case .keypad3: kVK_ANSI_Keypad3
    case .keypad4: kVK_ANSI_Keypad4
    case .keypad5: kVK_ANSI_Keypad5
    case .keypad6: kVK_ANSI_Keypad6
    case .keypad7: kVK_ANSI_Keypad7
    case .keypad8: kVK_ANSI_Keypad8
    case .keypad9: kVK_ANSI_Keypad9
    case .f1: kVK_F1
    case .f2: kVK_F2
    case .f3: kVK_F3
    case .f4: kVK_F4
    case .f5: kVK_F5
    case .f6: kVK_F6
    case .f7: kVK_F7
    case .f8: kVK_F8
    case .f9: kVK_F9
    case .f10: kVK_F10
    case .f11: kVK_F11
    case .f12: kVK_F12
    case .f13: kVK_F13
    case .f14: kVK_F14
    case .f15: kVK_F15
    case .f16: kVK_F16
    case .f17: kVK_F17
    case .f18: kVK_F18
    case .f19: kVK_F19
    case .f20: kVK_F20
    case .minus: kVK_ANSI_Minus
    case .equal: kVK_ANSI_Equal
    case .leftSquareBracket: kVK_ANSI_LeftBracket
    case .rightSquareBracket: kVK_ANSI_RightBracket
    case .backslash: kVK_ANSI_Backslash
    case .semicolon: kVK_ANSI_Semicolon
    case .quote: kVK_ANSI_Quote
    case .comma: kVK_ANSI_Comma
    case .period: kVK_ANSI_Period
    case .slash: kVK_ANSI_Slash
    case .backtick: kVK_ANSI_Grave
    case .tab: kVK_Tab
    case .space: kVK_Space
    case .enter: kVK_Return
    case .escape: kVK_Escape
    case .backspace: kVK_Delete
    case .forwardDelete: kVK_ForwardDelete
    case .left: kVK_LeftArrow
    case .right: kVK_RightArrow
    case .up: kVK_UpArrow
    case .down: kVK_DownArrow
    case .home: kVK_Home
    case .end: kVK_End
    case .pageUp: kVK_PageUp
    case .pageDown: kVK_PageDown
    }
  }
}
