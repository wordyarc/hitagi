import Foundation
import HitagiCore
import HitagiIPC
import Testing

@testable import HitagiPlatform

private struct SocketError: Error {
  let code: Int32
}

private struct NoReply: Error {}

private final class Client {
  private let descriptor: Int32
  private var decoder = FrameDecoder()

  init(path: String) throws {
    descriptor = try Self.connected(to: path)
  }

  private static func connected(to path: String) throws -> Int32 {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw SocketError(code: errno) }
    var enabled: Int32 = 1
    setsockopt(
      descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    guard let address = UnixSocket.address(path: path),
      UnixSocket.withSocketAddress(address, { connect(descriptor, $0, $1) }) == 0
    else {
      let code = errno
      Darwin.close(descriptor)
      throw SocketError(code: code)
    }
    return descriptor
  }

  deinit {
    Darwin.close(descriptor)
  }

  func disconnect() {
    shutdown(descriptor, SHUT_RDWR)
  }

  func send(_ arguments: [String], version: Int = IPC.protocolVersion) throws {
    try send(
      bytes: Frame.encode(
        try JSONEncoder().encode(IPCRequest(arguments: arguments, version: version))))
  }

  func send(bytes frame: Data) throws {
    var offset = 0
    while offset < frame.count {
      let written = frame.withUnsafeBytes {
        write(descriptor, $0.baseAddress! + offset, $0.count - offset)
      }
      guard written > 0 else { throw SocketError(code: errno) }
      offset += written
    }
  }

  func receive(waitingAtMost milliseconds: Int = 5000) throws -> IPCResponse? {
    var timeout = timeval(
      tv_sec: milliseconds / 1000, tv_usec: Int32(milliseconds % 1000 * 1000))
    setsockopt(
      descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      if let frame = try decoder.next() {
        return try JSONDecoder().decode(IPCResponse.self, from: frame)
      }
      let count = read(descriptor, &buffer, buffer.count)
      if count == 0 { return nil }
      guard count > 0 else { throw SocketError(code: errno) }
      decoder.append(buffer[..<count])
    }
  }

  func receive(until stdout: String) throws {
    while let response = try receive() {
      if response.stdout == stdout { return }
    }
    throw NoReply()
  }
}

private func settle(_ server: isolated IPCServer) {
  server.preconditionIsolated()
}

@Suite(.timeLimit(.minutes(1)))
struct IPCServerTests {
  private let path =
    (IPC.userTemporaryDirectory() as NSString)
    .appendingPathComponent("hitagi-\(UUID().uuidString.prefix(8)).sock")
  private let mailbox = MainMailbox()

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
      configFile: ConfigFile(
        url: FileManager.default.temporaryDirectory.appending(path: "hitagi-missing.toml")))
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

  private func subscribe(_ client: Client, to server: IPCServer) async throws {
    try client.send(["events"])
    for _ in 0..<100 {
      server.broadcast(.modeChanged("ready"))
      await settle(server)
      if (try? client.receive(waitingAtMost: 100)) != nil {
        return
      }
    }
    throw NoReply()
  }

  @Test func aCommandIsAnsweredWithTheResultTheMainActorSendsBack() async throws {
    let server = await started()
    defer { server.stop() }
    let client = try Client(path: path)
    try client.send(["focus", "left"])
    let request = try await nextCommand()
    #expect(request.commands == [.focus(.left)])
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
