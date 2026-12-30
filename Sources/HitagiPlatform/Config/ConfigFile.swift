import AppKit
import HitagiConfig
import HitagiCore

struct ConfigFile: Sendable {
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

  func read() -> ConfigSources {
    let contents: ConfigSources.Contents
    do {
      contents = .data(try Data(contentsOf: url))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      contents = .missing
    } catch {
      contents = .unreadable(error.localizedDescription)
    }
    return ConfigSources(contents: contents, presets: readPresets())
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

  func load(_ sources: ConfigSources) -> ConfigLoad {
    sources.load(path: displayPath, presetsDirectory: display(presetsDirectory))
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
