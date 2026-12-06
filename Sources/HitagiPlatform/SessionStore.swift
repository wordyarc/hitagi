import Foundation
import HitagiCore
import HitagiIPC

struct SessionStore: Sendable {
  private struct Contents: Codable {
    var bootTime: Int64
    var session: SavedSession
  }

  static let fileName = "hitagi-session.json"

  let url: URL
  let bootTime: Int64

  static func standard() -> SessionStore {
    SessionStore(
      url: URL(filePath: IPC.userTemporaryDirectory(), directoryHint: .isDirectory)
        .appending(path: fileName, directoryHint: .notDirectory),
      bootTime: systemBootTime())
  }

  func load() -> SavedSession? {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch {
      Diagnostics.driver.notice("Cannot read the saved session: \(error, privacy: .public)")
      return nil
    }
    do {
      let contents = try JSONDecoder().decode(Contents.self, from: data)
      return contents.bootTime == bootTime ? contents.session : nil
    } catch {
      Diagnostics.driver.notice("Ignoring the saved session: \(error, privacy: .public)")
      return nil
    }
  }

  func save(_ session: SavedSession) {
    do {
      let data = try JSONEncoder().encode(Contents(bootTime: bootTime, session: session))
      try data.write(to: url, options: .atomic)
    } catch {
      Diagnostics.driver.error("Cannot save the session: \(error, privacy: .public)")
    }
  }

  static func systemBootTime() -> Int64 {
    var time = timeval()
    var size = MemoryLayout<timeval>.size
    guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return 0 }
    return Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
  }
}
