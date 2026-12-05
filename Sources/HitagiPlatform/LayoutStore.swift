import Foundation
import HitagiCore
import HitagiIPC

struct LayoutStore: Sendable {
  private struct Contents: Codable {
    var bootTime: Int64
    var layout: SavedLayout
  }

  static let fileName = "hitagi-layout.json"

  let url: URL
  let bootTime: Int64

  static func standard() -> LayoutStore {
    LayoutStore(
      url: URL(filePath: IPC.userTemporaryDirectory(), directoryHint: .isDirectory)
        .appending(path: fileName, directoryHint: .notDirectory),
      bootTime: systemBootTime())
  }

  func load() -> SavedLayout? {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    } catch {
      Diagnostics.driver.notice("Cannot read the saved layout: \(error, privacy: .public)")
      return nil
    }
    do {
      let contents = try JSONDecoder().decode(Contents.self, from: data)
      return contents.bootTime == bootTime ? contents.layout : nil
    } catch {
      Diagnostics.driver.notice("Ignoring the saved layout: \(error, privacy: .public)")
      return nil
    }
  }

  func save(_ layout: SavedLayout) {
    do {
      let data = try JSONEncoder().encode(Contents(bootTime: bootTime, layout: layout))
      try data.write(to: url, options: .atomic)
    } catch {
      Diagnostics.driver.error("Cannot save the layout: \(error, privacy: .public)")
    }
  }

  static func systemBootTime() -> Int64 {
    var time = timeval()
    var size = MemoryLayout<timeval>.size
    guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return 0 }
    return Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
  }
}
