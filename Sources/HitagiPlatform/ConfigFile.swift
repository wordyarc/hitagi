import AppKit
import HitagiConfig
import HitagiCore

struct ConfigFile: Sendable {
  enum Contents: Hashable, Sendable {
    case missing
    case data(Data)
    case unreadable(String)
  }

  struct Snapshot: Hashable, Sendable {
    var contents: Contents
    var presets: [String: Data] = [:]
  }

  let url: URL

  static func defaultURL(environment: [String: String]) -> URL {
    let base =
      environment["XDG_CONFIG_HOME"].flatMap {
        $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory)
      } ?? URL.homeDirectory.appending(path: ".config", directoryHint: .isDirectory)
    return base.appending(components: "hitagi", "hitagi.toml", directoryHint: .notDirectory)
  }

  var displayPath: String { display(url) }

  var presetsDirectory: URL {
    url.deletingLastPathComponent().appending(path: "presets", directoryHint: .isDirectory)
  }

  var watchedDirectories: [String] {
    let path = url.path(percentEncoded: false)
    let entry = Self.resolvingExistingPrefix(of: (path as NSString).deletingLastPathComponent)
    let target = (Self.resolvingExistingPrefix(of: path) as NSString).deletingLastPathComponent
    let presets = Self.resolvingExistingPrefix(of: presetsDirectory.path(percentEncoded: false))
    return Set([entry, target, presets]).sorted()
  }

  static func resolvingExistingPrefix(of path: String) -> String {
    var prefix = path
    var missing: [String] = []
    while true {
      if let resolved = realpath(prefix, nil) {
        defer { free(resolved) }
        return missing.reversed().reduce(String(cString: resolved)) {
          ($0 as NSString).appendingPathComponent($1)
        }
      }
      let parent = (prefix as NSString).deletingLastPathComponent
      guard !parent.isEmpty, parent != prefix else { return path }
      missing.append((prefix as NSString).lastPathComponent)
      prefix = parent
    }
  }

  var editor: URL {
    let workspace = NSWorkspace.shared
    return workspace.urlForApplication(toOpen: url)
      ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
      ?? URL(filePath: "/System/Applications/TextEdit.app", directoryHint: .isDirectory)
  }

  func read() -> Snapshot {
    let contents: Contents
    do {
      contents = .data(try Data(contentsOf: url))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      contents = .missing
    } catch {
      contents = .unreadable(error.localizedDescription)
    }
    return Snapshot(contents: contents, presets: readPresets())
  }

  func preset(named name: String) -> String? {
    readPresets()[name].flatMap { String(validating: $0, as: UTF8.self) }
      ?? Config.builtInPresets[name]
  }

  private func readPresets() -> [String: Data] {
    let files =
      (try? FileManager.default.contentsOfDirectory(
        at: presetsDirectory, includingPropertiesForKeys: nil)) ?? []
    var presets: [String: Data] = [:]
    for file in files where file.pathExtension == "toml" {
      presets[file.deletingPathExtension().lastPathComponent] = try? Data(contentsOf: file)
    }
    return presets
  }

  enum Outcome {
    case missing
    case failed(String)
    case decoded(DecodedConfig, errors: [String])
  }

  func load(_ snapshot: Snapshot) -> Outcome {
    switch snapshot.contents {
    case .missing:
      return .missing
    case .unreadable(let reason):
      return .failed("\(displayPath): \(reason)")
    case .data(let data):
      guard let text = String(validating: data, as: UTF8.self) else {
        return .failed("\(displayPath): The file is not valid UTF-8")
      }
      var presets: [String: String] = [:]
      var errors: [String] = []
      for (name, data) in snapshot.presets.sorted(by: { $0.key < $1.key }) {
        if let text = String(validating: data, as: UTF8.self) {
          presets[name] = text
        } else {
          errors.append("\(display(presetURL(named: name))): The file is not valid UTF-8")
        }
      }
      do {
        let decoded = try Config.decode(toml: text, presets: presets)
        return .decoded(decoded, errors: errors + decoded.errors.map { describe($0, in: snapshot) })
      } catch {
        return .failed(describe(error, in: snapshot))
      }
    }
  }

  func decode(_ snapshot: Snapshot) -> Event {
    switch load(snapshot) {
    case .missing:
      Diagnostics.config.notice("No config at \(displayPath, privacy: .public), using defaults")
      return .configLoaded(.default)
    case .failed(let message):
      Diagnostics.config.error("\(message, privacy: .public)")
      return .configFailed(message)
    case .decoded(let decoded, let errors):
      for error in errors {
        Diagnostics.config.error("\(error, privacy: .public)")
      }
      Diagnostics.config.notice("Loaded \(displayPath, privacy: .public)")
      return .configLoaded(decoded.config, errors: errors)
    }
  }

  private func describe(_ error: ConfigError, in snapshot: Snapshot) -> String {
    let file =
      switch error.preset {
      case nil: displayPath
      case let name? where snapshot.presets[name] != nil: display(presetURL(named: name))
      case let name?: "built-in preset '\(name)'"
      }
    return "\(file):\(error.line):\(error.column): \(error.message)"
  }

  private func presetURL(named name: String) -> URL {
    presetsDirectory.appending(path: "\(name).toml", directoryHint: .notDirectory)
  }

  private func display(_ url: URL) -> String {
    (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
  }

  func createIfMissing() throws {
    guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    do {
      try Data(Config.templateTOML.utf8).write(to: url, options: .withoutOverwriting)
      Diagnostics.config.notice("Created \(displayPath, privacy: .public) from the template")
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
    }
  }
}
