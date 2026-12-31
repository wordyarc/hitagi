import Foundation
import HitagiCore
import HitagiIPC
import Synchronization
import Testing

@testable import HitagiConfig
@testable import HitagiPlatform

private final class TestWorker: WorkerTarget {
  let events: WorkerEventSource
  let submissions = Mutex<[WorkerBatch]>([])

  init(eventInbox: EventInbox) {
    events = WorkerEventSource(pid: ProcessID(rawValue: 42), inbox: eventInbox)
  }

  func submit(_ effects: [AppEffect], trace: LatencyTrace?) {
    #expect(!Thread.isMainThread)
    var inbox = WorkerInbox()
    inbox.add(effects, trace: trace, at: 0)
    submissions.withLock { $0.append(inbox.take()) }
  }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EventLoopTests {
  private let path =
    (IPC.userTemporaryDirectory() as NSString)
    .appendingPathComponent("hitagi-\(UUID().uuidString.prefix(8)).sock")
  private let configURL = FileManager.default.temporaryDirectory
    .appending(path: "hitagi-tests-\(UUID().uuidString).toml")
  private let inbox = EventInbox()
  private let snapshot = StateSnapshot(CoreState(config: .default))
  private let latency = LatencyRecorder()
  private let presenter: Presenter
  private let loop: EventLoop
  private let server: IPCServer

  init() async {
    let utility = DispatchSerialQueue(label: "hitagi.tests.utility")
    let file = ConfigFile(url: configURL)
    presenter = Presenter(overlays: nil, latency: latency)
    server = IPCServer(
      path: path, snapshot: snapshot, latency: latency, inbox: inbox, configFile: file)
    loop = EventLoop(
      inbox: inbox, latency: latency, utility: utility,
      shellQueue: DispatchSerialQueue(label: "hitagi.tests.shell"),
      registry: WorkerRegistry(
        inbox: inbox, focusRevisions: FocusRevisions(), latency: latency,
        axQueue: DispatchSerialQueue(label: "hitagi.tests.ax"), observesOnly: true),
      configWatcher: ConfigWatcher(file: file, queue: utility) { [inbox] in inbox.post($0) },
      server: server, snapshot: snapshot, persistence: nil, input: nil,
      presenter: presenter, recorder: nil)
    loop.start()
    server.start()
    await settle(server)
    let frame = Rect(x: 0, y: 0, width: 1000, height: 600)
    inbox.post(
      .monitorsChanged([
        Monitor(
          id: MonitorID(rawValue: "main"), name: "Display", frame: frame, visibleFrame: frame,
          isMain: true)
      ]))
  }

  private func finish() {
    presenter.stop()
    server.stop()
    loop.finish()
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

  @Test func subscribersHearBothModeChangesWhileTheMenuSkipsTheIntermediateMode() async throws {
    defer { finish() }
    inbox.post(.configLoaded(.default))
    _ = try await ask(["workspace", "1"])
    let subscriber = try Client(path: path)
    try await subscribe(subscriber, to: server)
    presenter.displayLatest()
    var modes: [ModeName] = []
    presenter.onStatusChange = { modes.append($0.mode) }
    inbox.acceptHotkeys(from: .tap)
    #expect(inbox.press(Hotkey([.option, .shift], .semicolon), from: .tap, delay: 0))
    #expect(inbox.press(Hotkey([], .f), from: .tap, delay: 0))
    #expect(!inbox.press(Hotkey([], .f), from: .tap, delay: 0))
    try subscriber.receive(until: "mode>>service\n")
    try subscriber.receive(until: "mode>>main\n")
    presenter.displayLatest()
    #expect(modes.isEmpty)
    #expect(snapshot.current.mode == .main)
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
    #expect(snapshot.current.config.innerGap == 3)
    try Data("gaps = \n".utf8).write(to: configURL)
    let failed = try #require(try await ask(["reload"]))
    #expect(failed.exitCode == 1)
    #expect(failed.stderr.contains("Expected a value"))
    #expect(snapshot.current.config.innerGap == 3)
  }

  @Test func eventsOfAppsWithoutAWorkerAreDropped() async throws {
    defer { finish() }
    let stray = ProcessID(rawValue: 42)
    let window = WindowInfo(
      id: WindowID(rawValue: 1), pid: stray, title: "Late",
      frame: Rect(x: 10, y: 10, width: 300, height: 200))
    inbox.post(.windowCreated(window))
    inbox.post(.appSnapshot(stray, [window]))
    #expect(try await ask(["mode", "main"]) == IPCResponse(exitCode: 0))
    #expect(snapshot.current.windows.isEmpty)
  }

  @Test func hotkeysAndIPCProgressWhileTheMainThreadIsOccupied() async throws {
    defer { finish() }
    inbox.post(.configLoaded(.default))
    _ = try await ask(["workspace", "1"])
    let client = try Client(path: path)
    inbox.acceptHotkeys(from: .tap)
    #expect(inbox.press(Hotkey(.option, .digit2), from: .tap, delay: 1_000_000))
    try client.send(["mode", "main"])
    #expect(try client.receive()?.exitCode == 0)
    #expect(snapshot.current.focusedWorkspace == "2")
    let summaries = latency.summaries(resetting: false)
    let stages = summaries.map(\.stage)
    #expect(summaries.first { $0.stage == .tap }?.p50 == 1_000_000)
    #expect(!stages.contains(.carbon))
    #expect(stages.contains(.hotkey))
    #expect(stages.contains(.model))
    #expect(stages.contains(.submit))
  }

  @Test func failedExternalCommandsAndReloadsUseTheResultingBindings() async throws {
    defer { finish() }
    inbox.post(.configLoaded(.default))
    inbox.acceptHotkeys(from: .tap)
    let f = Hotkey([], .f)
    let workspace = Hotkey(.option, .digit2)
    inbox.post(.command(CommandRequest(commands: try Command.parse("fullscreen; mode service"))))
    _ = try await ask(["workspace", "1"])
    #expect(snapshot.current.mode == .main)
    #expect(!inbox.press(f, from: .tap, delay: 0))
    #expect(inbox.press(workspace, from: .tap, delay: 0))
    var config = Config.default
    config.modes = [BindingMode(name: .main, bindings: [Keybinding(f, [.mode(.main)])])]
    inbox.post(.configLoaded(config))
    _ = try await ask(["close"])
    #expect(snapshot.current.focusedWorkspace == "2")
    #expect(!inbox.press(workspace, from: .tap, delay: 0))
    #expect(inbox.press(f, from: .tap, delay: 0))
  }

  @Test func workerReceivesEachHotkeyWhileMainWaitsAndIgnoresReplacedWorker() async throws {
    defer { finish() }
    let old = TestWorker(eventInbox: inbox)
    let current = TestWorker(eventInbox: inbox)
    let id = WindowID(rawValue: 7)
    let window = WindowInfo(
      id: id, pid: current.events.pid, title: "Test",
      frame: Rect(x: 0, y: 0, width: 300, height: 200))
    inbox.post(.configLoaded(.default))
    inbox.post(.attach(old))
    inbox.post(.attach(current))
    let retired = Mutex(false)
    inbox.post(.detach(old.events) { retired.withLock { $0 = true } })
    current.events.post(.appSnapshot(current.events.pid, [window]))
    old.events.post(.windowDestroyed(id))
    _ = try await ask(["workspace", "1"])
    try switchWhileMainIsOccupied()
    #expect(retired.withLock { $0 })
    #expect(old.submissions.withLock { $0.isEmpty })
    #expect(snapshot.current.windows[id] != nil)
    let batches = current.submissions.withLock { $0.filter { !$0.traces.isEmpty } }
    #expect(batches.flatMap(\.traces).map(\.id) == (1...100).map(UInt64.init))
    for (index, batch) in batches.enumerated() {
      let placements = index.isMultiple(of: 2) ? batch.hidden : batch.shown
      #expect(placements.map(\.window) == [id])
    }
  }

  private func switchWhileMainIsOccupied() throws {
    let input = RunLoopExecutor(name: "test.input")
    defer { input.stop() }
    let posted = DispatchSemaphore(value: 0)
    inbox.acceptHotkeys(from: .tap)
    input.perform { [inbox] in
      for _ in 0..<50 {
        #expect(inbox.press(Hotkey(.option, .digit2), from: .tap, delay: 0))
        #expect(inbox.press(Hotkey(.option, .digit1), from: .tap, delay: 0))
      }
      posted.signal()
    }
    try #require(posted.wait(timeout: .now() + 2) == .success)
    let client = try Client(path: path)
    try client.send(["mode", "main"])
    try #require(try client.receive()?.exitCode == 0)
  }

  @Test func shutdownDrainsPendingInputAndRevealsHiddenWindowsBeforeCompletion() async throws {
    defer { server.stop() }
    let worker = TestWorker(eventInbox: inbox)
    let id = WindowID(rawValue: 10)
    let window = WindowInfo(
      id: id, pid: worker.events.pid, title: "Test",
      frame: Rect(x: 0, y: 0, width: 300, height: 200))
    inbox.post(.configLoaded(.default))
    inbox.post(.attach(worker))
    worker.events.post(.appSnapshot(worker.events.pid, [window]))
    _ = try await ask(["workspace", "1"])
    #expect(inbox.press(Hotkey(.option, .digit2), from: .carbon, delay: 0))
    await withCheckedContinuation { continuation in
      loop.finish { continuation.resume() }
    }
    #expect(snapshot.current.readiness.isTerminating)
    #expect(snapshot.current.focusedWorkspace == "2")
    #expect(!inbox.press(Hotkey(.option, .digit1), from: .carbon, delay: 0))
    let batches = worker.submissions.withLock { $0 }
    #expect(batches.last?.shown.map(\.window) == [id])
    #expect(batches.dropLast().last?.hidden.map(\.window) == [id])
  }
}
