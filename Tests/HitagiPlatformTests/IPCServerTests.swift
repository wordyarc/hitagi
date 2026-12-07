import Foundation
import HitagiConfig
import HitagiCore
import HitagiIPC
import Testing

@testable import HitagiPlatform

@Suite(.timeLimit(.minutes(1)))
struct IPCServerTests {
  private let path =
    (IPC.userTemporaryDirectory() as NSString)
    .appendingPathComponent("hitagi-\(UUID().uuidString.prefix(8)).sock")
  private let mailbox = MainMailbox()
  private let configURL = FileManager.default.temporaryDirectory
    .appending(path: "hitagi-tests-\(UUID().uuidString).toml")

  private func server(on monitor: String = "Display") -> IPCServer {
    var state = CoreState(config: .blank)
    let frame = Rect(x: 0, y: 0, width: 1000, height: 600)
    _ = reduce(
      &state,
      .monitorsChanged([
        Monitor(
          id: MonitorID(rawValue: monitor), name: monitor, frame: frame, visibleFrame: frame,
          isMain: true)
      ]))
    return IPCServer(
      path: path, snapshot: StateSnapshot(state), latency: LatencyMonitor(), mailbox: mailbox,
      configFile: ConfigFile(url: configURL))
  }

  private func started(on monitor: String = "Display") async -> IPCServer {
    let server = server(on: monitor)
    server.start()
    await settle(server)
    return server
  }

  private func monitors() throws -> String? {
    let client = try Client(path: path)
    try client.send(["query", "monitors"])
    return try client.receive()?.stdout
  }

  private func nextCommand() async throws -> CommandRequest {
    for _ in 0..<500 {
      for case .event(.command(let request)) in mailbox.take() {
        return request
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw NoReply()
  }

  @Test func aCommandIsAnsweredWithTheResultTheMainActorSendsBack() async throws {
    let server = await started()
    defer { server.stop() }
    let client = try Client(path: path)
    try client.send(["focus", "left"], window: 7)
    let request = try await nextCommand()
    #expect(request.commands == [.focus(.left)])
    #expect(request.window == WindowID(rawValue: 7))
    server.reply(try #require(request.id), .failure(.noFocusedWindow))
    #expect(try client.receive() == IPCResponse(stderr: "No window is focused\n", exitCode: 1))
    #expect(try client.receive() == nil)
  }

  @Test func eachClientGetsTheAnswerToItsOwnCommand() async throws {
    let server = await started()
    defer { server.stop() }
    let left = try Client(path: path)
    try left.send(["focus", "left"])
    let leftRequest = try await nextCommand()
    let right = try Client(path: path)
    try right.send(["focus", "right"])
    let rightRequest = try await nextCommand()
    #expect(leftRequest.commands == [.focus(.left)])
    #expect(rightRequest.commands == [.focus(.right)])
    server.reply(try #require(rightRequest.id), .success)
    server.reply(try #require(leftRequest.id), .failure(.noFocusedWindow))
    #expect(try right.receive() == IPCResponse(exitCode: 0))
    #expect(try left.receive() == IPCResponse(stderr: "No window is focused\n", exitCode: 1))
  }

  @Test(arguments: [
    (Frame.encode(Data("{".utf8)), "Malformed request\n"),
    (
      withUnsafeBytes(of: UInt32(Frame.maximumLength + 1).bigEndian) { Data($0) },
      "Request is too large\n"
    ),
  ])
  func brokenRequestsAreAnsweredAndTheServerKeepsServing(_ bytes: Data, _ message: String)
    async throws
  {
    let server = await started()
    defer { server.stop() }
    let client = try Client(path: path)
    try client.send(bytes: bytes)
    #expect(try client.receive() == IPCResponse(stderr: message, exitCode: 2))
    #expect(try client.receive() == nil)
    #expect(mailbox.take().isEmpty)
    #expect(try monitors()?.contains("Display") == true)
  }

  @Test func onlyTheOwnerCanOpenTheSocket() async throws {
    let server = await started()
    defer { server.stop() }
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
  }

  @Test func configQueriesReadTheFileOnDisk() async throws {
    let server = await started()
    defer {
      server.stop()
      try? FileManager.default.removeItem(at: configURL)
    }
    func ask(_ arguments: [String]) throws -> IPCResponse? {
      let client = try Client(path: path)
      try client.send(arguments)
      return try client.receive()
    }
    #expect(try ask(["config", "show"])?.exitCode == 0)
    try Data("gaps = 3\ninner-gap = 1\n".utf8).write(to: configURL)
    let shown = try #require(try ask(["config", "show"]))
    #expect(shown.stdout.contains("inner = 3  # over preset hitagi"))
    #expect(shown.stderr.contains("Unknown key 'inner-gap'"))
    #expect(shown.exitCode == 1)
    #expect(
      try ask(["config", "preset", "dwm"])
        == IPCResponse(stdout: try #require(Config.builtInPresets["dwm"]), exitCode: 0))
    #expect(
      try ask(["config", "preset", "nope"])
        == IPCResponse(stderr: "Unknown preset 'nope'\n", exitCode: 1))
    #expect(mailbox.take().isEmpty)
  }

  @Test func aClientOfAnotherProtocolIsTurnedAway() async throws {
    let server = await started()
    defer { server.stop() }
    let client = try Client(path: path)
    try client.send(["query", "workspaces"], version: IPC.protocolVersion + 1)
    let response = try #require(try client.receive())
    #expect(response.exitCode == 2)
    #expect(response.stderr.contains("protocol"))
    #expect(mailbox.take().isEmpty)
  }

  @Test func subscribersThatLeftDoNotStopTheOthers() async throws {
    let server = await started()
    defer { server.stop() }
    let leaving = try Client(path: path)
    try await subscribe(leaving, to: server)
    let staying = try Client(path: path)
    try await subscribe(staying, to: server)
    leaving.disconnect()
    server.broadcast(.workspaceFocused("3"))
    server.broadcast(.workspaceFocused("4"))
    try staying.receive(until: "workspace>>4\n")
  }

  @Test func aSubscriberThatStopsReadingIsCutOff() async throws {
    let server = await started()
    defer { server.stop() }
    let slow = try Client(path: path)
    try await subscribe(slow, to: server)
    let broadcasts = 50_000
    for _ in 0..<broadcasts {
      server.broadcast(.workspaceFocused("2"))
    }
    await settle(server)
    var received = 0
    while try slow.receive() != nil {
      received += 1
    }
    #expect(received < broadcasts)
  }

  @Test func stoppingEndsEverySubscription() async throws {
    let server = await started()
    let subscriber = try Client(path: path)
    try await subscribe(subscriber, to: server)
    server.stop()
    await settle(server)
    while try subscriber.receive() != nil {}
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test func aSecondServerLeavesTheRunningOneAlone() async throws {
    let first = await started(on: "First")
    defer { first.stop() }
    let second = await started(on: "Second")
    defer { second.stop() }
    #expect(try monitors()?.contains("First") == true)
    first.stop()
    await settle(first)
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test func aSocketLeftByACrashIsReplaced() async throws {
    let stale = socket(AF_UNIX, SOCK_STREAM, 0)
    let address = try #require(UnixSocket.address(path: path))
    #expect(UnixSocket.withSocketAddress(address) { bind(stale, $0, $1) } == 0)
    Darwin.close(stale)
    #expect(FileManager.default.fileExists(atPath: path))
    let server = await started()
    defer { server.stop() }
    #expect(try monitors()?.contains("Display") == true)
  }
}
