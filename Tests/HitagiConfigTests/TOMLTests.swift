import Testing

@testable import HitagiConfig
@testable import HitagiCore

private func render(_ value: TOMLValue) -> String {
  switch value {
  case .string(let text): "\"\(text)\""
  case .integer(let integer): String(integer)
  case .float(let float): String(float)
  case .boolean(let boolean): String(boolean)
  case .array(let items): "[" + items.map { render($0.value) }.joined(separator: ", ") + "]"
  case .table(let table): render(table)
  }
}

private func render(_ table: TOMLTable) -> String {
  "{" + table.entries.map { "\($0.key): \(render($0.item.value))" }.joined(separator: ", ") + "}"
}

private func parse(_ text: String) throws -> String {
  render(try TOML.parse(text))
}

struct TOMLTests {
  @Test func emptyDocumentsAndCommentsAreEmptyTables() throws {
    #expect(try parse("") == "{}")
    #expect(try parse("# only a comment\n\n   # indented\n") == "{}")
  }

  @Test func documentsKeepTablesArraysAndOrder() throws {
    let text = #"""
      title = "hitagi" # trailing comment
      flags = [true, false]
      nested = [ [1, 2], ["a", 'b'], ]
      multi = [
        1, # one
        2,
      ]
      point = { x = 1, y.z = 2 }

      [server]
      host = "localhost"
      "quoted key" = 1
      site."google.com" = true

      [a.b.c]
      d = 1

      [a]
      e = 2

      [[fruits]]
      name = "apple"

      [fruits.physical]
      color = "red"

      [[fruits.varieties]]
      name = "red delicious"

      [[fruits.varieties]]
      name = "granny smith"

      [[fruits]]
      name = "banana"
      """#
    #expect(
      try parse(text)
        == "{title: \"hitagi\", flags: [true, false], nested: [[1, 2], [\"a\", \"b\"]], "
        + "multi: [1, 2], point: {x: 1, y: {z: 2}}, "
        + "server: {host: \"localhost\", quoted key: 1, site: {google.com: true}}, "
        + "a: {b: {c: {d: 1}}, e: 2}, "
        + "fruits: [{name: \"apple\", physical: {color: \"red\"}, "
        + "varieties: [{name: \"red delicious\"}, {name: \"granny smith\"}]}, {name: \"banana\"}]}")
  }

  @Test func subtablesMayExtendDottedTablesAndArrayElements() throws {
    #expect(try parse("[a]\nb.c = 1\n[a.b.d]\ne = 2") == "{a: {b: {c: 1, d: {e: 2}}}}")
    #expect(
      try parse("[[a]]\n[a.b]\nx = 1\n[[a]]\n[a.b]\nx = 2") == "{a: [{b: {x: 1}}, {b: {x: 2}}]}")
  }

  @Test func basicStringsUnderstandEscapes() throws {
    let table = try TOML.parse(#"text = "tab\t \"q\" \\ \u00E9 \U0001F600 \x41 \e \b\f\r\n""#)
    #expect(table["text"]?.value == .string("tab\t \"q\" \\ é 😀 A \u{1B} \u{08}\u{0C}\r\n"))
  }

  @Test func literalAndMultilineStrings() throws {
    let table = try TOML.parse(
      #"""
      literal = 'C:\Users\nodejs'
      empty = ""
      lines = """
      Roses are red
      Violets are blue"""
      folded = """\
          The quick brown \
          fox."""
      raw = '''
      first line
        second'''
      quotes = """say ""hi"" twice"""""
      single = '''it's'''
      """#)
    #expect(table["literal"]?.value == .string(#"C:\Users\nodejs"#))
    #expect(table["empty"]?.value == .string(""))
    #expect(table["lines"]?.value == .string("Roses are red\nViolets are blue"))
    #expect(table["folded"]?.value == .string("The quick brown fox."))
    #expect(table["raw"]?.value == .string("first line\n  second"))
    #expect(table["quotes"]?.value == .string(#"say ""hi"" twice"""#))
    #expect(table["single"]?.value == .string("it's"))
  }

  @Test func numbers() throws {
    #expect(
      try parse("n = [+99, 42, 0, -17, 1_000, 0xDEAD_beef, 0o755, 0b1101]")
        == "{n: [99, 42, 0, -17, 1000, 3735928559, 493, 13]}")
    #expect(
      try parse("n = [1.0, 3.1415, -0.01, 5e+22, 1e06, -2E-2, 224_617.445_991, inf, +inf, -inf]")
        == "{n: [1.0, 3.1415, -0.01, 5e+22, 1000000.0, -0.02, 224617.445991, inf, inf, -inf]}")
    guard case .float(let value)? = try TOML.parse("n = -nan")["n"]?.value else {
      Issue.record("nan is not a float")
      return
    }
    #expect(value.isNaN)
  }

  @Test func byteOrderMarkAndWindowsLineEndingsAreAccepted() throws {
    #expect(try parse("\u{FEFF}a = 1\r\nb = 2\r\n") == "{a: 1, b: 2}")
  }

  @Test func positionsPointAtKeysValuesAndHeaders() throws {
    let root = try TOML.parse("a = 1\n[t]\n  key = \"v\"")
    #expect(root.entries[1].position == TOMLPosition(line: 2, column: 2))
    guard case .table(let table)? = root["t"]?.value else {
      Issue.record("t is not a table")
      return
    }
    #expect(root["t"]?.position == TOMLPosition(line: 2, column: 1))
    #expect(table.entries[0].position == TOMLPosition(line: 3, column: 3))
    #expect(table.entries[0].item.position == TOMLPosition(line: 3, column: 9))
  }

  @Test func nestingUpToTheLimitParses() throws {
    let depth = TOML.maximumNesting
    let arrays =
      "a = " + String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
    #expect(try parse(arrays) == "{a: " + arrays.dropFirst(4) + "}")
    let tables =
      "a = " + String(repeating: "{b = ", count: depth - 1) + "{}"
      + String(repeating: "}", count: depth - 1)
    #expect(throws: Never.self) { try TOML.parse(tables) }
  }

  @Test(arguments: ["[", "{b = "])
  func deepNestingIsAnErrorAndNotAStackOverflow(_ opening: String) {
    #expect(throws: ConfigDecodingError.self) {
      try TOML.parse("a = " + String(repeating: opening, count: 10_000))
    }
  }

  @Test(arguments: [
    ("a = 1\na = 2", 2, 1, "'a' is defined more than once"),
    ("[a]\n[a]", 2, 1, "Table 'a' is defined more than once"),
    ("[a]\nb.c = 1\n[a.b]", 3, 1, "Table 'a.b' is defined more than once"),
    ("[a.b.c]\n[a]\nb.d = 1", 3, 1, "'a.b' cannot be extended with dotted keys"),
    ("a = {b = 1}\n[a]", 2, 1, "Table 'a' is defined more than once"),
    ("a = [1]\n[[a]]", 2, 1, "'a' is already defined and is not an array of tables"),
    ("a = 1\n[a.b]", 2, 2, "'a' is already defined as a value"),
    ("a = \"abc", 1, 5, "Unterminated string"),
    ("a = \"abc\nb = 1", 1, 5, "Unterminated string"),
    ("a = 'abc", 1, 5, "Unterminated string"),
    ("a = \"\\q\"", 1, 6, "Invalid escape '\\q'"),
    ("a = \"\\u12\"", 1, 6, "Expected 4 hexadecimal digits in the escape"),
    ("a = \"\u{01}\"", 1, 6, "Control characters must be escaped"),
    ("\"\"\"a\"\"\" = 1", 1, 1, "A key cannot be a multi-line string"),
    ("a = 01", 1, 5, "Invalid value '01'"),
    ("a = 1__0", 1, 5, "Invalid value '1__0'"),
    ("a = 9223372036854775808", 1, 5, "Invalid value '9223372036854775808'"),
    ("a = yes", 1, 5, "Invalid value 'yes'"),
    ("a = 1979-05-27", 1, 5, "Dates and times are not supported"),
    ("a = 07:32:00", 1, 5, "Dates and times are not supported"),
    ("a = 1 2", 1, 7, "Expected the end of the line, found '2'"),
    ("a = [1, 2", 1, 10, "Expected ',' or ']' in the array"),
    ("a = {b = 1 c = 2}", 1, 12, "Expected ',' or '}' in the inline table"),
    ("= 1", 1, 1, "Expected a key"),
    ("a = ", 1, 5, "Expected a value"),
    ("a 1", 1, 3, "Expected '=' after 'a'"),
    ("[a\nb = 1", 1, 3, "Expected ']' after the table name"),
    ("a = 1\r b", 1, 6, "A carriage return must be followed by a line feed"),
    (
      "a = " + String(repeating: "[", count: 65), 1, 69,
      "Arrays and inline tables nest deeper than 64 levels"
    ),
    (
      "a = " + String(repeating: "{b = ", count: 65), 1, 325,
      "Arrays and inline tables nest deeper than 64 levels"
    ),
  ])
  func errorsPointAtTheProblem(_ text: String, _ line: Int, _ column: Int, _ message: String) {
    #expect(throws: ConfigDecodingError(line: line, column: column, message: message)) {
      try TOML.parse(text)
    }
  }
}
