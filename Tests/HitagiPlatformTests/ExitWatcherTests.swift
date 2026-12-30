import Foundation
import HitagiCore
import Testing

@testable import HitagiPlatform

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ExitWatcherTests {
  private func launch() throws -> (process: Process, pid: ProcessID) {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["30"]
    try process.run()
    return (process, ProcessID(rawValue: process.processIdentifier))
  }

  private func waitForExit(of pid: ProcessID, during action: () -> Void = {}) async {
    var watcher: ExitWatcher?
    await withCheckedContinuation { continuation in
      watcher = ExitWatcher(pid) { continuation.resume() }
      action()
    }
    withExtendedLifetime(watcher) {}
  }

  @Test func reportsAProcessThatIsKilled() async throws {
    let (process, pid) = try launch()
    await waitForExit(of: pid) { kill(pid.rawValue, SIGKILL) }
    process.waitUntilExit()
    #expect(process.terminationReason == .uncaughtSignal)
  }

  @Test func reportsAProcessThatHasAlreadyExited() async throws {
    let (process, pid) = try launch()
    process.terminate()
    process.waitUntilExit()
    await waitForExit(of: pid)
  }

  @Test func aReleasedWatcherStaysSilent() async throws {
    let (process, pid) = try launch()
    var reports = 0
    var watcher: ExitWatcher? = ExitWatcher(pid) { reports += 1 }
    withExtendedLifetime(watcher) {}
    watcher = nil
    await waitForExit(of: pid) { process.terminate() }
    #expect(reports == 0)
  }
}
