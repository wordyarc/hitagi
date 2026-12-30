import Foundation
import HitagiCore

final class EventRecorder: Sendable {
  private struct Record: Encodable {
    let batch: Int
    let time: UInt64
    let event: Event
  }

  private let handle: FileHandle
  private let queue = DispatchQueue(label: "hitagi.recorder", qos: .utility)
  private let start = uptimeNanoseconds()

  init(url: URL) throws {
    guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil)
    else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
    handle = try FileHandle(forWritingTo: url)
  }

  func record(batch: Int, events: [Event]) {
    guard !events.isEmpty else { return }
    let time = uptimeNanoseconds() - start
    queue.async { [handle] in
      let encoder = JSONEncoder()
      encoder.outputFormatting = .sortedKeys
      var lines = Data()
      for event in events {
        guard let line = try? encoder.encode(Record(batch: batch, time: time, event: event)) else {
          continue
        }
        lines.append(line)
        lines.append(0x0A)
      }
      do {
        try handle.write(contentsOf: lines)
      } catch {
        Diagnostics.runtime.error("Cannot record events: \(error, privacy: .public)")
      }
    }
  }
}
