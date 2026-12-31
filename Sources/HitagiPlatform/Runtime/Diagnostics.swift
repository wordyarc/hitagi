import Foundation
import os

enum Diagnostics {
  static let subsystem = Bundle.main.bundleIdentifier ?? "hitagi"
  static let runtime = Logger(subsystem: subsystem, category: "runtime")
  static let worker = Logger(subsystem: subsystem, category: "worker")
  static let ipc = Logger(subsystem: subsystem, category: "ipc")
  static let hotkeys = Logger(subsystem: subsystem, category: "hotkeys")
  static let config = Logger(subsystem: subsystem, category: "config")
  static let signposts = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
  static let axSignposts = OSSignposter(subsystem: subsystem, category: "ax")
}

extension OSSignposter {
  func measure<Result, Failure: Error>(
    _ name: StaticString, _ body: () throws(Failure) -> Result
  ) throws(Failure) -> Result {
    let interval = beginInterval(name, id: makeSignpostID())
    defer { endInterval(name, interval) }
    return try body()
  }
}

func uptimeNanoseconds() -> UInt64 {
  clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}
