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
          command = .tree(.focusParent)
        } else if argument == "child" {
          command = .tree(.focusChild)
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
        command = .edit(.move(direction))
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
      command = .tree(.joinWith(try parser.direction()))
    case "split":
      let argument = try parser.positional()
      guard let split = Split(argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .tree(.split(split))
    case "layout":
      command = .layout(try parser.list(LayoutKind.init(rawValue:)))
    case "container-layout":
      command = .tree(.containerLayout(try parser.list(ContainerLayout.init)))
    case "orientation":
      command = .edit(.orientation(try parser.list(Orientation.init)))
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
      command = .edit(.resize(dimension, amount))
    case "master-size":
      let argument = try parser.positional()
      guard let amount = Adjustment<Double>(percentage: argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .masterStack(.size(amount))
    case "master-count":
      let argument = try parser.positional()
      guard let amount = Adjustment<Int>(argument) else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .masterStack(.count(amount))
    case "consume-or-expel":
      let argument = try parser.positional()
      guard let direction = Direction(argument), direction.orientation == .horizontal else {
        throw .invalidArgument(command: name, argument: argument)
      }
      command = .scroll(.consumeOrExpel(direction))
    case "column-width":
      let argument = try parser.positional()
      if let order = Order(argument) {
        command = .scroll(.columnWidth(.preset(order)))
      } else if let amount = Adjustment<Double>(percentage: argument) {
        command = .scroll(.columnWidth(.share(amount)))
      } else {
        throw .invalidArgument(command: name, argument: argument)
      }
    case "maximize-column":
      command = .scroll(.maximizeColumn(try parser.toggle(default: .toggle)))
    case "center-column":
      command = .scroll(.centerColumn)
    case "balance-sizes":
      command = .edit(.balanceSizes)
    case "flatten-workspace-tree":
      command = .tree(.flatten)
    case "fullscreen":
      let keepsOuterGaps = !parser.flag("--no-outer-gaps")
      command = .fullscreen(try parser.toggle(default: .toggle), keepsOuterGaps: keepsOuterGaps)
    case "workspace":
      command = .workspace(try parser.workspaceTarget(allowsAutoBackAndForth: true))
    case "workspace-back-and-forth":
      command = .workspace(.backAndForth)
    case "move-to-workspace":
      let follows = parser.flag("--focus-follows-window")
      command = .moveToWorkspace(
        try parser.workspaceTarget(allowsAutoBackAndForth: false), focusFollowsWindow: follows)
    case "focus-monitor":
      command = .focusMonitor(try parser.monitorTarget())
    case "move-workspace-to-monitor":
      command = .moveWorkspaceToMonitor(try parser.monitorTarget())
    case "move-to-monitor":
      let follows = parser.flag("--focus-follows-window")
      command = .moveToMonitor(try parser.monitorTarget(), focusFollowsWindow: follows)
    case "close":
      command = .close
    case "mode":
      command = .mode(ModeName(rawValue: try parser.positional()))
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

extension Command {
  var name: String {
    switch self {
    case .focus, .focusInOrder, .focusWindow, .focusKind: "focus"
    case .moveInOrder: "move"
    case .swap: "swap"
    case .promote: "promote"
    case .edit(let edit): edit.name
    case .tree(let command): command.name
    case .masterStack(let command): command.name
    case .scroll(let command): command.name
    case .layout: "layout"
    case .float: "float"
    case .fullscreen: "fullscreen"
    case .workspace: "workspace"
    case .moveToWorkspace: "move-to-workspace"
    case .focusMonitor: "focus-monitor"
    case .moveWorkspaceToMonitor: "move-workspace-to-monitor"
    case .moveToMonitor: "move-to-monitor"
    case .close: "close"
    case .mode: "mode"
    case .exec: "exec"
    case .reloadConfig: "reload-config"
    case .enable: "enable"
    }
  }
}

extension LayoutEdit {
  var name: String {
    switch self {
    case .move: "move"
    case .resize(let dimension, _): "resize \(dimension.name)"
    case .balanceSizes: "balance-sizes"
    case .orientation: "orientation"
    }
  }
}

extension TreeCommand {
  var name: String {
    switch self {
    case .focusParent: "focus parent"
    case .focusChild: "focus child"
    case .joinWith: "join-with"
    case .split: "split"
    case .containerLayout: "container-layout"
    case .flatten: "flatten-workspace-tree"
    }
  }
}

extension MasterStackCommand {
  var name: String {
    switch self {
    case .size: "master-size"
    case .count: "master-count"
    }
  }
}

extension ScrollCommand {
  var name: String {
    switch self {
    case .consumeOrExpel: "consume-or-expel"
    case .columnWidth: "column-width"
    case .maximizeColumn: "maximize-column"
    case .centerColumn: "center-column"
    }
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

  mutating func workspaceTarget(allowsAutoBackAndForth: Bool) throws(CommandParseError)
    -> WorkspaceTarget
  {
    let wrapsAround = flag(Self.wrapAround)
    let autoBackAndForth = allowsAutoBackAndForth && flag(Self.autoBackAndForth)
    let argument = try positional()
    if let order = Order(argument) {
      guard !autoBackAndForth else {
        throw .invalidArgument(command: command, argument: Self.autoBackAndForth)
      }
      return .relative(order, wrapsAround: wrapsAround)
    }
    guard !wrapsAround else { throw .invalidArgument(command: command, argument: Self.wrapAround) }
    return .name(WorkspaceName(rawValue: argument), autoBackAndForth: autoBackAndForth)
  }

  mutating func monitorTarget() throws(CommandParseError) -> MonitorTarget {
    let wrapsAround = flag(Self.wrapAround)
    let argument = try positional()
    if let order = Order(argument) {
      return .relative(order, wrapsAround: wrapsAround)
    }
    guard !wrapsAround else { throw .invalidArgument(command: command, argument: Self.wrapAround) }
    if let direction = Direction(argument) { return .direction(direction) }
    return .pattern(MonitorPattern(argument))
  }

  private static let wrapAround = "--wrap-around"
  private static let autoBackAndForth = "--auto-back-and-forth"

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
    guard
      let dimension = [Self.width, .height, .smart, .smartOpposite].first(where: { $0.name == text }
      )
    else { return nil }
    self = dimension
  }

  var name: String {
    switch self {
    case .width: "width"
    case .height: "height"
    case .smart: "smart"
    case .smartOpposite: "smart-opposite"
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
