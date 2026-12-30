import Foundation
import HitagiCore
import HitagiIPC

struct SessionStore: Sendable {
  private struct Contents: Codable {
    var bootSession: String
    var session: SavedSession
  }

  static let fileName = "hitagi-session.json"

  let url: URL
  let bootSession: String

  static func standard() -> SessionStore {
    SessionStore(
      url: URL(filePath: IPC.userTemporaryDirectory(), directoryHint: .isDirectory)
        .appending(path: fileName, directoryHint: .notDirectory),
      bootSession: systemBootSession())
  }

  func load() -> SavedSession? {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch {
      Diagnostics.runtime.notice("Cannot read the saved session: \(error, privacy: .public)")
      return nil
    }
    do {
      let contents = try JSONDecoder().decode(Contents.self, from: data)
      return contents.bootSession == bootSession ? contents.session : nil
    } catch {
      Diagnostics.runtime.notice("Ignoring the saved session: \(error, privacy: .public)")
      return nil
    }
  }

  func save(_ session: SavedSession) {
    do {
      let data = try JSONEncoder().encode(Contents(bootSession: bootSession, session: session))
      try data.write(to: url, options: .atomic)
    } catch {
      Diagnostics.runtime.error("Cannot save the session: \(error, privacy: .public)")
    }
  }

  static func systemBootSession() -> String {
    let name = "kern.bootsessionuuid"
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return "" }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "" }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }
}
