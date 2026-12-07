import Foundation

struct TOMLPosition: Hashable, Sendable {
  var line: Int
  var column: Int
}

enum TOMLValue: Equatable, Sendable {
  case string(String)
  case integer(Int)
  case float(Double)
  case boolean(Bool)
  case array([TOMLItem])
  case table(TOMLTable)
}

struct TOMLItem: Equatable, Sendable {
  var value: TOMLValue
  var position: TOMLPosition
}

struct TOMLTable: Equatable, Sendable {
  struct Entry: Equatable, Sendable {
    var key: String
    var position: TOMLPosition
    var item: TOMLItem
  }

  var entries: [Entry] = []

  subscript(key: String) -> TOMLItem? {
    entries.first { $0.key == key }?.item
  }
}

enum TOML {
  static let maximumNesting = 64

  static func parse(_ text: String) throws(ConfigDecodingError) -> TOMLTable {
    var parser = TOMLParser(text)
    return try parser.parseDocument()
  }
}

private struct KeyPart {
  var name: String
  var position: TOMLPosition
}

private enum Slot {
  case value(TOMLItem, key: TOMLPosition)
  case table(TableBuilder, key: TOMLPosition)
  case tables([TableBuilder], key: TOMLPosition)
}

private final class TableBuilder {
  enum Origin {
    case implicit
    case header
    case dotted
  }

  var origin: Origin
  var position: TOMLPosition
  let path: [String]
  private var entries: [(key: String, slot: Slot)] = []
  private var index: [String: Int] = [:]

  init(origin: Origin, position: TOMLPosition, path: [String]) {
    self.origin = origin
    self.position = position
    self.path = path
  }

  subscript(key: String) -> Slot? {
    index[key].map { entries[$0].slot }
  }

  func set(_ slot: Slot, for key: String) {
    if let position = index[key] {
      entries[position].slot = slot
    } else {
      index[key] = entries.count
      entries.append((key, slot))
    }
  }

  func child(_ origin: Origin, at position: TOMLPosition, named name: String) -> TableBuilder {
    TableBuilder(origin: origin, position: position, path: path + [name])
  }

  func freeze() -> TOMLTable {
    TOMLTable(
      entries: entries.map { key, slot in
        switch slot {
        case .value(let item, let position):
          TOMLTable.Entry(key: key, position: position, item: item)
        case .table(let table, let position):
          TOMLTable.Entry(
            key: key, position: position,
            item: TOMLItem(value: .table(table.freeze()), position: table.position))
        case .tables(let tables, let position):
          TOMLTable.Entry(
            key: key, position: position,
            item: TOMLItem(
              value: .array(
                tables.map { TOMLItem(value: .table($0.freeze()), position: $0.position) }),
              position: position))
        }
      })
  }
}

private struct TOMLParser {
  private let scalars: [Unicode.Scalar]
  private var index = 0
  private var line = 1
  private var lineStart = 0
  private var depth = 0

  init(_ text: String) {
    var scalars = Array(text.unicodeScalars)
    if scalars.first == "\u{FEFF}" {
      scalars.removeFirst()
    }
    self.scalars = scalars
  }

  mutating func parseDocument() throws(ConfigDecodingError) -> TOMLTable {
    let root = TableBuilder(origin: .header, position: position, path: [])
    var table = root
    while true {
      skipWhitespace()
      guard let scalar = current else { break }
      switch scalar {
      case "#", "\n", "\r":
        break
      case "[":
        table = try parseHeader(in: root)
      default:
        try parseKeyValue(into: table)
      }
      try finishLine()
    }
    return root.freeze()
  }

  private var position: TOMLPosition {
    TOMLPosition(line: line, column: index - lineStart + 1)
  }

  private var current: Unicode.Scalar? { peek(0) }

  private func peek(_ distance: Int) -> Unicode.Scalar? {
    index + distance < scalars.count ? scalars[index + distance] : nil
  }

  private mutating func advance(by count: Int = 1) {
    for _ in 0..<count {
      if scalars[index] == "\n" {
        line += 1
        lineStart = index + 1
      }
      index += 1
    }
  }

  private mutating func consume(_ scalar: Unicode.Scalar) -> Bool {
    guard current == scalar else { return false }
    advance()
    return true
  }

  private mutating func expect(_ scalar: Unicode.Scalar, _ message: String)
    throws(ConfigDecodingError)
  {
    guard consume(scalar) else { throw error(message) }
  }

  private func error(_ message: String, at position: TOMLPosition? = nil) -> ConfigDecodingError {
    ConfigDecodingError(message, at: position ?? self.position)
  }

  private mutating func skipWhitespace() {
    while current == " " || current == "\t" {
      advance()
    }
  }

  private mutating func skipComment() {
    guard current == "#" else { return }
    while let scalar = current, scalar != "\n", scalar != "\r" {
      advance()
    }
  }

  private mutating func consumeNewline() throws(ConfigDecodingError) -> Bool {
    if consume("\n") { return true }
    guard current == "\r" else { return false }
    guard peek(1) == "\n" else { throw error("A carriage return must be followed by a line feed") }
    advance(by: 2)
    return true
  }

  private mutating func skipBlankLines() throws(ConfigDecodingError) {
    repeat {
      skipWhitespace()
      skipComment()
    } while try consumeNewline()
  }

  private mutating func finishLine() throws(ConfigDecodingError) {
    skipWhitespace()
    skipComment()
    guard let scalar = current, try !consumeNewline() else { return }
    throw error("Expected the end of the line, found '\(scalar)'")
  }

  private mutating func parseHeader(in root: TableBuilder) throws(ConfigDecodingError)
    -> TableBuilder
  {
    let start = position
    advance()
    let isArray = consume("[")
    let key = try parseKey()
    try expect("]", "Expected ']' after the table name")
    if isArray {
      try expect("]", "Expected ']]' after the array of tables name")
    }
    let parent = try parentTable(of: key, in: root)
    let last = key[key.count - 1]
    let name = path(of: key, in: root)
    if isArray {
      let table = parent.child(.header, at: start, named: last.name)
      switch parent[last.name] {
      case nil:
        parent.set(.tables([table], key: last.position), for: last.name)
      case .tables(let tables, let keyPosition):
        parent.set(.tables(tables + [table], key: keyPosition), for: last.name)
      default:
        throw error("'\(name)' is already defined and is not an array of tables", at: start)
      }
      return table
    }
    switch parent[last.name] {
    case nil:
      let table = parent.child(.header, at: start, named: last.name)
      parent.set(.table(table, key: last.position), for: last.name)
      return table
    case .table(let table, _) where table.origin == .implicit:
      table.origin = .header
      table.position = start
      return table
    default:
      throw error("Table '\(name)' is defined more than once", at: start)
    }
  }

  private func parentTable(of key: [KeyPart], in root: TableBuilder) throws(ConfigDecodingError)
    -> TableBuilder
  {
    var table = root
    for part in key.dropLast() {
      switch table[part.name] {
      case nil:
        let child = table.child(.implicit, at: part.position, named: part.name)
        table.set(.table(child, key: part.position), for: part.name)
        table = child
      case .table(let child, _):
        table = child
      case .tables(let tables, _):
        table = tables[tables.count - 1]
      case .value:
        throw error(
          "'\((table.path + [part.name]).joined(separator: "."))' is already defined as a value",
          at: part.position)
      }
    }
    return table
  }

  private mutating func parseKeyValue(into table: TableBuilder) throws(ConfigDecodingError) {
    let key = try parseKey()
    try expect("=", "Expected '=' after '\(path(of: key, in: table))'")
    skipWhitespace()
    let item = try parseValue()
    var target = table
    for part in key.dropLast() {
      switch target[part.name] {
      case nil:
        let child = target.child(.dotted, at: part.position, named: part.name)
        target.set(.table(child, key: part.position), for: part.name)
        target = child
      case .table(let child, _) where child.origin == .dotted:
        target = child
      default:
        throw error(
          "'\((target.path + [part.name]).joined(separator: "."))' cannot be extended with dotted keys",
          at: part.position)
      }
    }
    let last = key[key.count - 1]
    guard target[last.name] == nil else {
      throw error("'\(path(of: key, in: table))' is defined more than once", at: last.position)
    }
    target.set(.value(item, key: last.position), for: last.name)
  }

  private func path(of key: [KeyPart], in table: TableBuilder) -> String {
    (table.path + key.map(\.name)).joined(separator: ".")
  }

  private mutating func parseKey() throws(ConfigDecodingError) -> [KeyPart] {
    var parts: [KeyPart] = []
    repeat {
      skipWhitespace()
      let start = position
      let name: String
      switch current {
      case "\""?:
        name = try parseBasicString(allowsMultiline: false)
      case "'"?:
        name = try parseLiteralString(allowsMultiline: false)
      case let scalar? where scalar.isBareKey:
        var text = ""
        while let scalar = current, scalar.isBareKey {
          text.unicodeScalars.append(scalar)
          advance()
        }
        name = text
      default:
        throw error("Expected a key")
      }
      parts.append(KeyPart(name: name, position: start))
      skipWhitespace()
    } while consume(".")
    return parts
  }

  private mutating func parseValue() throws(ConfigDecodingError) -> TOMLItem {
    let start = position
    let value: TOMLValue
    switch current {
    case "\""?:
      value = .string(try parseBasicString(allowsMultiline: true))
    case "'"?:
      value = .string(try parseLiteralString(allowsMultiline: true))
    case "["?:
      value = .array(try parseArray())
    case "{"?:
      value = .table(try parseInlineTable())
    case let scalar? where scalar.isWordCharacter:
      var token = ""
      while let scalar = current, scalar.isWordCharacter {
        token.unicodeScalars.append(scalar)
        advance()
      }
      if let boolean = ["true": true, "false": false][token] {
        value = .boolean(boolean)
      } else if let number = Self.number(token) {
        value = number
      } else if token.wholeMatch(of: /\d{4}-\d{2}-\d{2}.*|\d{2}:\d{2}.*/) != nil {
        throw error("Dates and times are not supported", at: start)
      } else {
        throw error("Invalid value '\(token)'", at: start)
      }
    default:
      throw error("Expected a value")
    }
    return TOMLItem(value: value, position: start)
  }

  private mutating func enterNesting() throws(ConfigDecodingError) {
    guard depth < TOML.maximumNesting else {
      throw error("Arrays and inline tables nest deeper than \(TOML.maximumNesting) levels")
    }
    depth += 1
  }

  private mutating func parseArray() throws(ConfigDecodingError) -> [TOMLItem] {
    try enterNesting()
    defer { depth -= 1 }
    advance()
    var items: [TOMLItem] = []
    while true {
      try skipBlankLines()
      if consume("]") { return items }
      items.append(try parseValue())
      try skipBlankLines()
      if consume("]") { return items }
      try expect(",", "Expected ',' or ']' in the array")
    }
  }

  private mutating func parseInlineTable() throws(ConfigDecodingError) -> TOMLTable {
    try enterNesting()
    defer { depth -= 1 }
    let table = TableBuilder(origin: .dotted, position: position, path: [])
    advance()
    while true {
      try skipBlankLines()
      if consume("}") { return table.freeze() }
      try parseKeyValue(into: table)
      try skipBlankLines()
      if consume("}") { return table.freeze() }
      try expect(",", "Expected ',' or '}' in the inline table")
    }
  }

  private mutating func parseBasicString(allowsMultiline: Bool) throws(ConfigDecodingError)
    -> String
  {
    let start = position
    let isMultiline = peek(1) == "\"" && peek(2) == "\""
    guard !isMultiline || allowsMultiline else {
      throw error("A key cannot be a multi-line string")
    }
    advance(by: isMultiline ? 3 : 1)
    if isMultiline {
      _ = try consumeNewline()
    }
    var text = ""
    while true {
      guard let scalar = current else { throw error("Unterminated string", at: start) }
      if scalar == "\"" {
        if !isMultiline {
          advance()
          return text
        }
        if let extra = try closingQuotes("\"") {
          return text + String(repeating: "\"", count: extra)
        }
      }
      if isMultiline, try consumeNewline() {
        text.append("\n")
        continue
      }
      if scalar == "\\" {
        let escape = position
        advance()
        if isMultiline, current == " " || current == "\t" || current == "\n" || current == "\r" {
          skipWhitespace()
          guard try consumeNewline() else { throw error("Invalid escape '\\ '", at: escape) }
          while true {
            skipWhitespace()
            guard try consumeNewline() else { break }
          }
          continue
        }
        text.unicodeScalars.append(try parseEscape(at: escape))
        continue
      }
      guard scalar != "\n", scalar != "\r" else { throw error("Unterminated string", at: start) }
      guard scalar.isAllowedInString else { throw error("Control characters must be escaped") }
      text.unicodeScalars.append(scalar)
      advance()
    }
  }

  private mutating func parseLiteralString(allowsMultiline: Bool) throws(ConfigDecodingError)
    -> String
  {
    let start = position
    let isMultiline = peek(1) == "'" && peek(2) == "'"
    guard !isMultiline || allowsMultiline else {
      throw error("A key cannot be a multi-line string")
    }
    advance(by: isMultiline ? 3 : 1)
    if isMultiline {
      _ = try consumeNewline()
    }
    var text = ""
    while true {
      guard let scalar = current else { throw error("Unterminated string", at: start) }
      if scalar == "'" {
        if !isMultiline {
          advance()
          return text
        }
        if let extra = try closingQuotes("'") {
          return text + String(repeating: "'", count: extra)
        }
      }
      if isMultiline, try consumeNewline() {
        text.append("\n")
        continue
      }
      guard scalar != "\n", scalar != "\r" else { throw error("Unterminated string", at: start) }
      guard scalar.isAllowedInString else { throw error("Control characters are not allowed") }
      text.unicodeScalars.append(scalar)
      advance()
    }
  }

  private mutating func closingQuotes(_ quote: Unicode.Scalar) throws(ConfigDecodingError) -> Int? {
    var count = 0
    while peek(count) == quote {
      count += 1
    }
    guard count >= 3 else { return nil }
    guard count <= 5 else { throw error("Too many quotes at the end of a multi-line string") }
    advance(by: count)
    return count - 3
  }

  private mutating func parseEscape(at start: TOMLPosition) throws(ConfigDecodingError)
    -> Unicode.Scalar
  {
    guard let scalar = current, scalar != "\n", scalar != "\r" else {
      throw error("Unterminated escape", at: start)
    }
    advance()
    switch scalar {
    case "b": return "\u{08}"
    case "t": return "\t"
    case "n": return "\n"
    case "f": return "\u{0C}"
    case "r": return "\r"
    case "e": return "\u{1B}"
    case "\"": return "\""
    case "\\": return "\\"
    case "x": return try parseHexEscape(digits: 2, at: start)
    case "u": return try parseHexEscape(digits: 4, at: start)
    case "U": return try parseHexEscape(digits: 8, at: start)
    default: throw error("Invalid escape '\\\(scalar)'", at: start)
    }
  }

  private mutating func parseHexEscape(digits: Int, at start: TOMLPosition)
    throws(ConfigDecodingError)
    -> Unicode.Scalar
  {
    var value: UInt32 = 0
    for _ in 0..<digits {
      guard let digit = current.flatMap({ Character($0).hexDigitValue }) else {
        throw error("Expected \(digits) hexadecimal digits in the escape", at: start)
      }
      value = value * 16 + UInt32(digit)
      advance()
    }
    guard let scalar = Unicode.Scalar(value) else {
      throw error("The escape is not a Unicode scalar value", at: start)
    }
    return scalar
  }

  private static func number(_ token: String) -> TOMLValue? {
    switch token {
    case "inf", "+inf": return .float(.infinity)
    case "-inf": return .float(-.infinity)
    case "nan", "+nan", "-nan": return .float(.nan)
    default: break
    }
    for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where token.hasPrefix(prefix) {
      return digits(token.dropFirst(2), radix: radix)
        .flatMap { Int($0, radix: radix) }
        .map(TOMLValue.integer)
    }
    var rest = Substring(token)
    let sign = rest.first == "+" || rest.first == "-" ? String(rest.removeFirst()) : ""
    let exponentStart = rest.firstIndex { $0 == "e" || $0 == "E" }
    let pieces = rest[..<(exponentStart ?? rest.endIndex)]
      .split(separator: ".", omittingEmptySubsequences: false)
    guard pieces.count <= 2, let whole = digits(pieces[0], radix: 10),
      whole.count == 1 || whole.first != "0"
    else { return nil }
    guard pieces.count == 2 || exponentStart != nil else {
      return Int(sign + whole).map(TOMLValue.integer)
    }
    var text = sign + whole
    if pieces.count == 2 {
      guard let fraction = digits(pieces[1], radix: 10) else { return nil }
      text += "." + fraction
    }
    if let exponentStart {
      var exponent = rest[rest.index(after: exponentStart)...]
      let exponentSign =
        exponent.first == "+" || exponent.first == "-" ? String(exponent.removeFirst()) : ""
      guard let power = digits(exponent, radix: 10) else { return nil }
      text += "e" + exponentSign + power
    }
    return Double(text).map(TOMLValue.float)
  }

  private static func digits(_ text: Substring, radix: Int) -> String? {
    guard text.first?.hexDigitValue != nil, text.last?.hexDigitValue != nil,
      !text.contains("__")
    else { return nil }
    let digits = text.filter { $0 != "_" }
    guard digits.allSatisfy({ ($0.hexDigitValue ?? radix) < radix }) else { return nil }
    return digits
  }
}

extension Unicode.Scalar {
  fileprivate var isBareKey: Bool {
    ("a"..."z").contains(self) || ("A"..."Z").contains(self) || ("0"..."9").contains(self)
      || self == "_" || self == "-"
  }

  fileprivate var isWordCharacter: Bool {
    isBareKey || self == "+" || self == "." || self == ":"
  }

  fileprivate var isAllowedInString: Bool {
    self == "\t" || (value >= 0x20 && value != 0x7F)
  }
}
