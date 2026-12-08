import Foundation
import HitagiCore

struct ConfigChanges: Sendable {
  enum Origin: Hashable, Sendable {
    case defaults
    case preset(String)
    case file
  }

  private struct Setting: Sendable {
    var path: [String]
    var value: String
    var origin: Origin
    var inherited: (value: String, origin: Origin)?
  }

  private struct Rule: Sendable {
    var fields: [(key: String, value: String)]
    var origin: Origin
  }

  private var settings: [Setting] = []
  private var rules: [Rule] = []

  mutating func set(_ path: [String], to value: String, from origin: Origin) {
    if let index = settings.firstIndex(where: { $0.path == path }) {
      if settings[index].origin != origin {
        settings[index].inherited = (settings[index].value, settings[index].origin)
      }
      settings[index].value = value
      settings[index].origin = origin
    } else {
      settings.append(Setting(path: path, value: value, origin: origin))
    }
  }

  mutating func remove(under prefix: [String]) {
    settings.removeAll { $0.path.starts(with: prefix) }
  }

  mutating func add(_ fields: [(key: String, value: String)], from origin: Origin) {
    rules.append(Rule(fields: fields, origin: origin))
  }

  var values: [[String]: String] {
    Dictionary(settings.map { ($0.path, $0.value) }) { _, last in last }
  }

  func render(fileName: String, preset: String, defaults: [[String]: String]) -> String {
    let unbind = TOMLValue.string("unbind").rendered
    let changed = settings.filter { setting in
      let previous = setting.inherited?.value ?? defaults[setting.path] ?? unbind
      return setting.origin == .file && setting.value != previous
    }
    var tables: [[String]] = []
    var lines: [[String]: [String]] = [:]
    for setting in changed {
      let table = Array(setting.path.dropLast())
      if lines[table] == nil {
        tables.append(table)
      }
      let key = setting.path.last.map(tomlKey) ?? ""
      var line = "\(key) = \(setting.value)"
      if case .preset(let name)? = setting.inherited?.origin {
        line += "  # over preset \(name)"
      }
      lines[table, default: []].append(line)
    }
    let sectionOrder = ["gaps", "menu-bar", "layout", "workspace", "mode"]
    let ordered = tables.enumerated().sorted {
      let ranks = [$0, $1].map { sectionOrder.firstIndex(of: $0.element.first ?? "") ?? -1 }
      return (ranks[0], $0.offset) < (ranks[1], $1.offset)
    }
    var sections = ordered.map(\.element).map { table in
      let body = lines[table, default: []].joined(separator: "\n")
      return table.isEmpty ? body : "[\(table.map(tomlKey).joined(separator: "."))]\n\(body)"
    }
    sections += rules.filter { $0.origin == .file }.map { rule in
      (["[[rule]]"] + rule.fields.map { "\(tomlKey($0.key)) = \($0.value)" })
        .joined(separator: "\n")
    }
    guard !sections.isEmpty else {
      return "# \(fileName) changes nothing: hitagi runs on preset \(preset).\n"
    }
    let header = """
      # What \(fileName) changes on top of preset \(preset). `hitagi-cli config preset \(preset)`
      # prints the preset, and `hitagi-cli config defaults` the settings under it.
      """
    return ([header] + sections).joined(separator: "\n\n") + "\n"
  }
}

extension TOMLValue {
  var rendered: String {
    switch self {
    case .string(let text): tomlString(text)
    case .integer(let number): String(number)
    case .float(let number): number.rendered
    case .boolean(let flag): String(flag)
    case .array(let items): "[" + items.map(\.value.rendered).joined(separator: ", ") + "]"
    case .table(let table):
      table.entries.isEmpty
        ? "{}"
        : "{ "
          + table.entries.map { "\(tomlKey($0.key)) = \($0.item.value.rendered)" }
          .joined(separator: ", ") + " }"
    }
  }
}

extension Double {
  var rendered: String {
    rounded() == self && abs(self) < 1e15 ? String(Int(self)) : String(self)
  }
}

extension Insets {
  var rendered: String {
    guard Set([top, left, bottom, right]).count > 1 else { return top.rendered }
    return "{ top = \(top.rendered), left = \(left.rendered), bottom = \(bottom.rendered), "
      + "right = \(right.rendered) }"
  }
}

private func tomlKey(_ key: String) -> String {
  let isBare =
    !key.isEmpty
    && key.unicodeScalars.allSatisfy {
      ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
        || $0 == "-" || $0 == "_"
    }
  return isBare ? key : tomlString(key)
}

private func tomlString(_ text: String) -> String {
  var escaped = "\""
  for scalar in text.unicodeScalars {
    switch scalar {
    case "\"": escaped += "\\\""
    case "\\": escaped += "\\\\"
    case "\n": escaped += "\\n"
    case "\t": escaped += "\\t"
    case "\r": escaped += "\\r"
    case _ where scalar.value < 0x20 || scalar.value == 0x7F:
      escaped += "\\u" + String(scalar.value, radix: 16, uppercase: true).leftPadded(to: 4)
    default: escaped.unicodeScalars.append(scalar)
    }
  }
  return escaped + "\""
}

extension String {
  fileprivate func leftPadded(to length: Int) -> String {
    String(repeating: "0", count: max(length - count, 0)) + self
  }
}
