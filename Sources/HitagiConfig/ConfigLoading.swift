import Foundation
import HitagiCore

public struct ConfigFiles: Hashable, Sendable {
  public enum Contents: Hashable, Sendable {
    case missing
    case data(Data)
    case unreadable(String)
  }

  public var contents: Contents
  public var presets: [String: Data]

  public init(contents: Contents, presets: [String: Data] = [:]) {
    self.contents = contents
    self.presets = presets
  }

  public func load(path: String, presetsDirectory: String) -> ConfigLoad {
    switch contents {
    case .missing:
      return .missing
    case .unreadable(let reason):
      return .failed("\(path): \(reason)")
    case .data(let data):
      guard let text = String(validating: data, as: UTF8.self) else {
        return .failed("\(path): The file is not valid UTF-8")
      }
      func presetPath(_ name: String) -> String {
        (presetsDirectory as NSString).appendingPathComponent("\(name).toml")
      }
      func describe(_ error: ConfigError) -> String {
        let file =
          switch error.preset {
          case nil: path
          case let name? where presets[name] != nil: presetPath(name)
          case let name?: "built-in preset '\(name)'"
          }
        return "\(file):\(error.line):\(error.column): \(error.message)"
      }
      var texts: [String: String] = [:]
      var errors: [String] = []
      for (name, data) in presets.sorted(by: { $0.key < $1.key }) {
        if let text = String(validating: data, as: UTF8.self) {
          texts[name] = text
        } else {
          errors.append("\(presetPath(name)): The file is not valid UTF-8")
        }
      }
      do {
        let decoded = try Config.decode(toml: text, presets: texts)
        return .decoded(decoded, errors: errors + decoded.errors.map(describe))
      } catch {
        return .failed(describe(error))
      }
    }
  }
}

public enum ConfigLoad: Sendable {
  case missing
  case failed(String)
  case decoded(DecodedConfig, errors: [String])

  public var event: Event {
    switch self {
    case .missing: .configLoaded(.default)
    case .failed(let message): .configFailed(message)
    case .decoded(let decoded, let errors): .configLoaded(decoded.config, errors: errors)
    }
  }
}
