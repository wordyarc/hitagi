import AppKit
import HitagiCore

struct ConfigFile: Sendable {
  enum Contents: Hashable, Sendable {
    case missing
    case data(Data)
    case unreadable(String)
  }

  let url: URL

  static func defaultURL(environment: [String: String]) -> URL {
    let base =
      environment["XDG_CONFIG_HOME"].flatMap {
        $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory)
      } ?? URL.homeDirectory.appending(path: ".config", directoryHint: .isDirectory)
    return base.appending(components: "hitagi", "hitagi.toml", directoryHint: .notDirectory)
  }

  var displayPath: String {
    (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
  }

  var watchedDirectories: [String] {
    let path = url.path(percentEncoded: false)
    let entry = Self.resolvingExistingPrefix(of: (path as NSString).deletingLastPathComponent)
    let target = (Self.resolvingExistingPrefix(of: path) as NSString).deletingLastPathComponent
    return Set([entry, target]).sorted()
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

  func read() -> Contents {
    do {
      return .data(try Data(contentsOf: url))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return .missing
    } catch {
      return .unreadable(error.localizedDescription)
    }
  }

  func decode(_ contents: Contents) -> Event {
    switch contents {
    case .missing:
      Diagnostics.config.notice("No config at \(displayPath, privacy: .public), using defaults")
      return .configLoaded(.default)
    case .unreadable(let reason):
      return failure("\(displayPath): \(reason)")
    case .data(let data):
      guard let text = String(validating: data, as: UTF8.self) else {
        return failure("\(displayPath): The file is not valid UTF-8")
      }
      do {
        let config = try Config(toml: text)
        Diagnostics.config.notice("Loaded \(displayPath, privacy: .public)")
        return .configLoaded(config)
      } catch {
        return failure("\(displayPath):\(error)")
      }
    }
  }

  func createIfMissing() throws {
    guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    do {
      try Data(Config.defaultTOML.utf8).write(to: url, options: .withoutOverwriting)
      Diagnostics.config.notice("Created \(displayPath, privacy: .public) from the defaults")
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
    }
  }

  private func failure(_ message: String) -> Event {
    Diagnostics.config.error("\(message, privacy: .public)")
    return .configFailed(message)
  }
}
