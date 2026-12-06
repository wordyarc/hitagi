import Foundation

public enum CommandParseError: Error, Hashable, Sendable {
  case empty
  case unterminatedQuote
  case unknownCommand(String)
  case missingArgument(command: String)
  case invalidArgument(command: String, argument: String)
}

extension CommandParseError: CustomStringConvertible {
  public var description: String {
    switch self {
    case .empty: "No command given"
    case .unterminatedQuote: "Unterminated quote"
    case .unknownCommand(let name): "Unknown command '\(name)'"
    case .missingArgument(let command): "'\(command)' needs an argument"
    case .invalidArgument(let command, let argument):
      "Invalid argument '\(argument)' for '\(command)'"
    }
  }
}

extension Command {
  public static func parse(_ text: String) throws(CommandParseError) -> [Command] {
    var commands: [Command] = []
    for segment in try Tokenizer.segments(of: text) where !segment.tokens.isEmpty {
      let tokens = segment.tokens
      if tokens[0].value == "exec" {
        guard tokens.count > 1 else { throw .missingArgument(command: "exec") }
        let script = text[tokens[1].start..<segment.end].trimmingCharacters(in: .whitespaces)
        commands.append(.exec(script))
      } else {
        commands.append(try parse(arguments: tokens.map(\.value)))
      }
    }
    guard !commands.isEmpty else { throw .empty }
    return commands
  }

  public static func parse(arguments: [String]) throws(CommandParseError) -> Command {
    guard let name = arguments.first else { throw .empty }
    var parser = ArgumentParser(command: name, arguments: Array(arguments.dropFirst()))
    let command: Command
    switch name {
    case "focus":
      if let id = try parser.option("--window-id") {
        guard let raw = UInt32(id) else { throw .invalidArgument(command: name, argument: id) }
        command = .focusWindow(WindowID(rawValue: raw))
      } else {
        let argument = try parser.positional()
        if let direction = Direction(argument) {
          command = .focus(direction)
        } else if argument == "parent" {
          command = .focusParent
        } else if argument == "child" {
          command = .focusChild
        } else if let order = Order(argument) {
          command = .focusInOrder(order)
        } else if let kind = WindowKind(argument) {
          var kinds = [kind]
          while let argument = parser.nextPositional() {
            guard let kind = WindowKind(argument) else {
              throw .invalidArgument(command: name, argument: argument)
            }
            kinds.append(kind)
          }
          command = .focusKind(kinds)
        } else {
          throw .invalidArgument(command: name, argument: argument)
        }
      }
    case "move":
      let argument = try parser.positional()
      if let direction = Direction(argument) {
        command = .move(direction)
      } else if let order = Order(argument) {
        command = .moveInOrder(order)
      } else {
        throw .invalidArgument(command: name, argument: argument)
      }
    case "swap":
      command = .swap(try parser.direction())
    case "promote":
      command = .promote
    case "join-with":
      command = .joinWith(try parser.direction())
    case "split":
      let argument = try parser.positional()
      guard let split = Split(argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .split(split)
    case "layout":
      command = .layout(try parser.list(LayoutKind.init(rawValue:)))
    case "container-layout":
      command = .containerLayout(try parser.list(ContainerLayout.init))
    case "orientation":
      command = .orientation(try parser.list(Orientation.init))
    case "float":
      command = .float(try parser.toggle(default: .toggle))
    case "resize":
      let dimensionText = try parser.positional()
      let amountText = try parser.positional()
      guard let dimension = ResizeDimension(dimensionText) else {
        throw .invalidArgument(command: name, argument: dimensionText)
      }
      guard let amount = Adjustment<Double>(amountText) else {
        throw .invalidArgument(command: name, argument: amountText)
      }
      command = .resize(dimension, amount)
    case "master-size":
      let argument = try parser.positional()
      guard let amount = Adjustment<Double>(percentage: argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .masterSize(amount)
    case "master-count":
      let argument = try parser.positional()
      guard let amount = Adjustment<Int>(argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .masterCount(amount)
    case "consume-or-expel":
      let argument = try parser.positional()
      guard let direction = Direction(argument), direction.orientation == .horizontal else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .consumeOrExpel(direction)
    case "column-width":
      let argument = try parser.positional()
      if let order = Order(argument) {
        command = .columnWidth(.preset(order))
      } else if let amount = Adjustment<Double>(percentage: argument) {
        command = .columnWidth(.share(amount))
      } else {
        throw .invalidArgument(command: name, argument: argument)
      }
    case "maximize-column":
      command = .maximizeColumn(try parser.toggle(default: .toggle))
    case "center-column":
      command = .centerColumn
    case "balance-sizes":
      command = .balanceSizes
    case "flatten-workspace-tree":
      command = .flattenWorkspaceTree
    case "fullscreen":
      let keepsOuterGaps = !parser.flag("--no-outer-gaps")
      command = .fullscreen(try parser.toggle(default: .toggle), keepsOuterGaps: keepsOuterGaps)
    case "workspace":
      let wrapsAround = parser.flag("--wrap-around")
      let autoBackAndForth = parser.flag("--auto-back-and-forth")
      command = .workspace(
        try parser.workspaceTarget(), wrapsAround: wrapsAround, autoBackAndForth: autoBackAndForth)
    case "workspace-back-and-forth":
      command = .workspace(.backAndForth, wrapsAround: false, autoBackAndForth: false)
    case "move-to-workspace":
      let wrapsAround = parser.flag("--wrap-around")
      let follows = parser.flag("--focus-follows-window")
      command = .moveToWorkspace(
        try parser.workspaceTarget(), wrapsAround: wrapsAround, focusFollowsWindow: follows)
    case "focus-monitor":
      let wrapsAround = parser.flag("--wrap-around")
      command = .focusMonitor(try parser.monitorTarget(), wrapsAround: wrapsAround)
    case "move-workspace-to-monitor":
      let wrapsAround = parser.flag("--wrap-around")
      command = .moveWorkspaceToMonitor(try parser.monitorTarget(), wrapsAround: wrapsAround)
    case "move-to-monitor":
      let wrapsAround = parser.flag("--wrap-around")
      let follows = parser.flag("--focus-follows-window")
      command = .moveToMonitor(
        try parser.monitorTarget(), wrapsAround: wrapsAround, focusFollowsWindow: follows)
    case "close":
      command = .close
    case "mode":
      command = .mode(try parser.positional())
    case "exec":
      let words = parser.remaining()
      guard !words.isEmpty else { throw .missingArgument(command: name) }
      return .exec(words.map(shellQuoted).joined(separator: " "))
    case "reload-config":
      command = .reloadConfig
    case "enable":
      command = .enable(try parser.toggle())
    default:
      throw .unknownCommand(name)
    }
    try parser.finish()
    return command
  }
}

private func shellQuoted(_ word: String) -> String {
  let safe = word.allSatisfy { $0.isLetter || $0.isNumber || "-_./=:,@%+".contains($0) }
  return safe && !word.isEmpty
    ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

private struct ArgumentParser {
  let command: String
  var arguments: [String]

  mutating func flag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
  }

  mutating func option(_ name: String) throws(CommandParseError) -> String? {
    guard let index = arguments.firstIndex(of: name) else { return nil }
    guard arguments.indices.contains(index + 1) else { throw .missingArgument(command: command) }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
  }

  mutating func nextPositional() -> String? {
    arguments.isEmpty ? nil : arguments.removeFirst()
  }

  mutating func positional() throws(CommandParseError) -> String {
    guard let argument = nextPositional() else { throw .missingArgument(command: command) }
    return argument
  }

  mutating func remaining() -> [String] {
    defer { arguments.removeAll() }
    return arguments
  }

  mutating func list<Value>(_ parse: (String) -> Value?) throws(CommandParseError) -> [Value] {
    var values: [Value] = []
    while let argument = nextPositional() {
      guard let value = parse(argument) else {
        throw .invalidArgument(command: command, argument: argument)
      }
      values.append(value)
    }
    guard !values.isEmpty else { throw .missingArgument(command: command) }
    return values
  }

  mutating func direction() throws(CommandParseError) -> Direction {
    let argument = try positional()
    guard let direction = Direction(argument) else {
      throw .invalidArgument(command: command, argument: argument)
    }
    return direction
  }

  mutating func toggle(default fallback: Toggle? = nil) throws(CommandParseError) -> Toggle {
    guard let argument = nextPositional() else {
      guard let fallback else { throw .missingArgument(command: command) }
      return fallback
    }
    guard let toggle = Toggle(argument) else {
      throw .invalidArgument(command: command, argument: argument)
    }
    return toggle
  }

  mutating func workspaceTarget() throws(CommandParseError) -> WorkspaceTarget {
    switch try positional() {
    case "next": .next
    case "prev": .previous
    case let name: .name(name)
    }
  }

  mutating func monitorTarget() throws(CommandParseError) -> MonitorTarget {
    let argument = try positional()
    if let direction = Direction(argument) { return .direction(direction) }
    switch argument {
    case "next": return .next
    case "prev": return .previous
    default: return .pattern(MonitorPattern(argument))
    }
  }

  func finish() throws(CommandParseError) {
    if let extra = arguments.first { throw .invalidArgument(command: command, argument: extra) }
  }
}

extension Direction {
  init?(_ text: String) {
    switch text {
    case "left": self = .left
    case "right": self = .right
    case "up": self = .up
    case "down": self = .down
    default: return nil
    }
  }
}

extension WindowKind {
  init?(_ text: String) {
    switch text {
    case "floating": self = .floating
    case "tiling": self = .tiling
    default: return nil
    }
  }
}

extension Toggle {
  init?(_ text: String) {
    switch text {
    case "on": self = .on
    case "off": self = .off
    case "toggle": self = .toggle
    default: return nil
    }
  }
}

extension Order {
  init?(_ text: String) {
    switch text {
    case "next": self = .next
    case "prev": self = .previous
    default: return nil
    }
  }
}

extension Orientation {
  init?(_ text: String) {
    switch text {
    case "horizontal": self = .horizontal
    case "vertical": self = .vertical
    default: return nil
    }
  }
}

extension ContainerLayout {
  init?(_ text: String) {
    switch text {
    case "tiles": self = .tiles
    case "tabbed": self = .tabbed
    case "stacked": self = .stacked
    default: return nil
    }
  }
}

extension Split {
  init?(_ text: String) {
    switch text {
    case "horizontal": self = .horizontal
    case "vertical": self = .vertical
    case "toggle": self = .toggle
    default: return nil
    }
  }
}

extension ResizeDimension {
  init?(_ text: String) {
    switch text {
    case "width": self = .width
    case "height": self = .height
    case "smart": self = .smart
    case "smart-opposite": self = .smartOpposite
    default: return nil
    }
  }
}

extension Adjustment where Value == Double {
  init?(_ text: String) {
    guard let number = Double(text), number.isFinite else { return nil }
    self = text.hasPrefix("+") || text.hasPrefix("-") ? .by(number) : .to(number)
  }

  init?(percentage text: String) {
    guard text.hasSuffix("%"), let amount = Adjustment(String(text.dropLast())) else {
      return nil
    }
    self =
      switch amount {
      case .by(let percent): .by(percent / 100)
      case .to(let percent): .to(percent / 100)
      }
  }
}

extension Adjustment where Value == Int {
  init?(_ text: String) {
    guard let number = Int(text) else { return nil }
    self = text.hasPrefix("+") || text.hasPrefix("-") ? .by(number) : .to(number)
  }
}

private enum Tokenizer {
  struct Token {
    var value: String
    var start: String.Index
  }

  struct Segment {
    var tokens: [Token]
    var end: String.Index
  }

  static func segments(of text: String) throws(CommandParseError) -> [Segment] {
    var segments: [Segment] = []
    var tokens: [Token] = []
    var current: Token?
    var quote: Character?
    var index = text.startIndex

    func append(_ character: Character, at position: String.Index) {
      if current == nil { current = Token(value: "", start: position) }
      current?.value.append(character)
    }
    func flush() {
      if let token = current { tokens.append(token) }
      current = nil
    }

    while index < text.endIndex {
      let character = text[index]
      if let open = quote {
        if character == open {
          quote = nil
        } else if character == "\\", open == "\"", text.index(after: index) < text.endIndex {
          index = text.index(after: index)
          append(text[index], at: index)
        } else {
          append(character, at: index)
        }
      } else if character == "\"" || character == "'" {
        if current == nil { current = Token(value: "", start: index) }
        quote = character
      } else if character == "\\" {
        let next = text.index(after: index)
        if next < text.endIndex {
          if current == nil { current = Token(value: "", start: index) }
          index = next
          current?.value.append(text[index])
        }
      } else if character.isWhitespace {
        flush()
      } else if character == ";" {
        flush()
        segments.append(Segment(tokens: tokens, end: index))
        tokens = []
      } else {
        append(character, at: index)
      }
      index = text.index(after: index)
    }
    guard quote == nil else { throw .unterminatedQuote }
    flush()
    segments.append(Segment(tokens: tokens, end: text.endIndex))
    return segments
  }
}
