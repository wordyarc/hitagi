import Foundation

enum Shell {
  static func spawn(_ script: String) {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", script]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      Diagnostics.driver.error(
        "Cannot run '\(script, privacy: .public)': \(error, privacy: .public)")
    }
  }
}
