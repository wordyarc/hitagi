import Foundation
import HitagiCore
import HitagiIPC
import Testing

@testable import HitagiConfig
@testable import HitagiPlatform

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EventLoopTests {
  private let path =
    (IPC.userTemporaryDirectory() as NSString)
    .appendingPathComponent("hitagi-\(UUID().uuidString.prefix(8)).sock")
  private let configURL = FileManager.default.temporaryDirectory
    .appending(path: "hitagi-tests-\(UUID().uuidString).toml")
  private let mailbox = MainMailbox()
  private let latency = LatencyMonitor()
  private let loop: EventLoop
  private let server: IPCServer

  init() async {
    let utility = DispatchSerialQueue(label: "hitagi.tests.utility")
    let snapshot = StateSnapshot(CoreState(config: .default))
    let file = ConfigFile(url: configURL)
    server = IPCServer(
      path: path, snapshot: snapshot, latency: latency, mailbox: mailbox, configFile: file)
    loop = EventLoop(
      mailbox: mailbox, latency: latency, utility: utility,
      pool: WorkerPool(
        mailbox: mailbox, focusRevisions: FocusRevisions(), latency: latency,
        axQueue: DispatchSerialQueue(label: "hitagi.tests.ax"), isReadOnly: false),
      configWatcher: ConfigWatcher(file: file, queue: utility) { [mailbox] in mailbox.post($0) },
      server: server, snapshot: snapshot, persistence: nil, hotkeys: nil,
      windowList: WindowListSync(mailbox: mailbox, queue: utility), overlays: nil, recorder: nil)
    loop.start()
    server.start()
    await settle(server)
    let frame = Rect(x: 0, y: 0, width: 1000, height: 600)
    mailbox.post(
      .monitorsChanged([
        Monitor(
          id: MonitorID(rawValue: "main"), name: "Display", frame: frame, visibleFrame: frame,
          isMain: true)
      ]))
  }

  private func finish() {
    server.stop()
    try? FileManager.default.removeItem(at: configURL)
  }

  private func ask(_ arguments: [String]) async throws -> IPCResponse? {
    try await Task.detached { [path] in
      let client = try Client(path: path)
      try client.send(arguments)
      return try client.receive()
    }.value
  }

  @Test func commandsFromTheCLIRunAndQueriesSeeWhatTheyChanged() async throws {
    defer { finish() }
    #expect(
      try await ask(["close"])
        == IPCResponse(stderr: "No window is focused\n", exitCode: 1))
    #expect(try await ask(["workspace", "web"]) == IPCResponse(exitCode: 0))
    let workspaces = try #require(try await ask(["query", "workspaces"]))
    #expect(workspaces.stdout.contains("web * on Display"))
  }

  @Test func subscribersHearWhatACommandChanged() async throws {
    defer { finish() }
    let answer = try await Task.detached { [path, server] in
      let subscriber = try Client(path: path)
      try await subscribe(subscriber, to: server)
      let client = try Client(path: path)
      try client.send(["workspace", "web"])
      let answer = try client.receive()
      try subscriber.receive(until: "workspace>>web\n")
      return answer
    }.value
    #expect(answer == IPCResponse(exitCode: 0))
  }

  @Test func reloadAnswersOnceTheFileIsReadAgainAndTellsSubscribers() async throws {
    defer { finish() }
    try Data("gaps = 3\n".utf8).write(to: configURL)
    let answer = try await Task.detached { [path, server] in
      let subscriber = try Client(path: path)
      try await subscribe(subscriber, to: server)
      let client = try Client(path: path)
      try client.send(["reload"])
      let answer = try client.receive()
      try subscriber.receive(until: "config>>loaded\n")
      return answer
    }.value
    #expect(answer == IPCResponse(exitCode: 0))
    #expect(loop.state.config.innerGap == 3)
    try Data("gaps = \n".utf8).write(to: configURL)
    let failed = try #require(try await ask(["reload"]))
    #expect(failed.exitCode == 1)
    #expect(failed.stderr.contains("Expected a value"))
    #expect(loop.state.config.innerGap == 3)
  }

  @Test func eventsOfAppsWithoutAWorkerAreDropped() async throws {
    defer { finish() }
    let stray = ProcessID(rawValue: 42)
    let window = WindowInfo(
      id: WindowID(rawValue: 1), pid: stray, title: "Late",
      frame: Rect(x: 10, y: 10, width: 300, height: 200))
    mailbox.post(.windowCreated(window))
    mailbox.post(.appSnapshot(stray, [window]))
    #expect(try await ask(["mode", "main"]) == IPCResponse(exitCode: 0))
    #expect(loop.state.windows.isEmpty)
  }

  @Test func hotkeysAreReducedAtOnceAndTimed() async throws {
    defer { finish() }
    loop.press(Hotkey(.option, .digit2), delay: 1_000_000)
    #expect(loop.state.focusedWorkspace == "2")
    #expect(latency.summaries(resetting: false).map(\.stage).contains(.hotkey))
  }
}
