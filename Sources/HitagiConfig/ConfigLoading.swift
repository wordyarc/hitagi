import Foundation
import HitagiCore

public struct ConfigSources: Hashable, Sendable {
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
      return .failed(ConfigError(file: path, message: reason))
    case .data(let data):
      guard let text = String(validating: data, as: UTF8.self) else {
        return .failed(ConfigError(file: path, message: Self.invalidUTF8))
      }
      func presetPath(_ name: String) -> String {
        (presetsDirectory as NSString).appendingPathComponent("\(name).toml")
      }
      func locate(_ error: ConfigDecodingError) -> ConfigError {
        let file =
          switch error.preset {
          case nil: path
          case let name? where presets[name] != nil: presetPath(name)
          case let name?: "built-in preset '\(name)'"
          }
        return ConfigError(
          file: file, position: ConfigError.Position(line: error.line, column: error.column),
          message: error.message)
      }
      var texts: [String: String] = [:]
      var errors: [ConfigError] = []
      for (name, data) in presets.sorted(by: { $0.key < $1.key }) {
        if let text = String(validating: data, as: UTF8.self) {
          texts[name] = text
        } else {
          errors.append(ConfigError(file: presetPath(name), message: Self.invalidUTF8))
        }
      }
      do {
        let decoded = try Config.decode(toml: text, presets: texts)
        return .decoded(decoded, errors: errors + decoded.errors.map(locate))
      } catch {
        return .failed(locate(error))
      }
    }
  }

  private static let invalidUTF8 = "The file is not valid UTF-8"
}

public enum ConfigLoad: Sendable {
  case missing
  case failed(ConfigError)
  case decoded(DecodedConfig, errors: [ConfigError])
}
