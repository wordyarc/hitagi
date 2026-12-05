import Foundation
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

  var displayPath: String {
    (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
  }

  func load() -> Event {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      Diagnostics.config.notice("No config at \(displayPath, privacy: .public), using defaults")
      return .configLoaded(.default)
    } catch {
      return failure("\(displayPath): \(error.localizedDescription)")
    }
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

  private func failure(_ message: String) -> Event {
    Diagnostics.config.error("\(message, privacy: .public)")
    return .configFailed(message)
  }
}
