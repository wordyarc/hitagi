import Foundation

enum Shell {
  private static let defaultSearchPath = "/usr/bin:/bin:/usr/sbin:/sbin"
  private static let packageManagerDirectories = [
    "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
  ]

  private static let spawnEnvironment = environment(
    inheriting: ProcessInfo.processInfo.environment,
    executableDirectory: Bundle.main.executableURL?.deletingLastPathComponent().path)

  static func environment(inheriting base: [String: String], executableDirectory: String?)
    -> [String: String]
  {
    let inherited = (base["PATH"] ?? defaultSearchPath).split(separator: ":").map(String.init)
    let added = ([executableDirectory].compactMap { $0 } + packageManagerDirectories)
      .filter { !inherited.contains($0) }
    var environment = base
    environment["PATH"] = (added + inherited).joined(separator: ":")
    return environment
  }

  static func spawn(_ script: String) {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", script]
    process.environment = spawnEnvironment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { process in
      guard process.terminationReason != .exit || process.terminationStatus != 0 else { return }
      Diagnostics.runtime.notice(
        "'\(script, privacy: .public)' exited with status \(process.terminationStatus)")
    }
    do {
      try process.run()
    } catch {
      Diagnostics.runtime.error(
        "Cannot run '\(script, privacy: .public)': \(error, privacy: .public)")
    }
  }
}
