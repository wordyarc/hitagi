import Foundation
import HitagiConfig
import HitagiCore
import HitagiIPC

actor IPCServer {
  private final class Connection {
    let descriptor: Int32
    let reader: any DispatchSourceRead
    let writer: any DispatchSourceWrite
    var decoder = FrameDecoder()
    var outgoing: [UInt8] = []
    var isWriterResumed = false
    var subscription: Bool?
    var closesWhenFlushed = false
    var openSources = 2

    init(descriptor: Int32, reader: any DispatchSourceRead, writer: any DispatchSourceWrite) {
      self.descriptor = descriptor
      self.reader = reader
      self.writer = writer
    }
  }

  private static let subscriberBufferLimit = 1 << 20

  private nonisolated let queue = DispatchSerialQueue(label: "hitagi.ipc", qos: .userInitiated)
  private let path: String
  private let snapshot: StateSnapshot
  private let latency: LatencyMonitor
  private let mailbox: MainMailbox
  private let configFile: ConfigFile
  private var listener: (any DispatchSourceRead)?
  private var connections: [UInt64: Connection] = [:]
  private var cancelling: [UInt64: Connection] = [:]
  private var pendingReplies: [RequestID: UInt64] = [:]
  private var nextConnectionID: UInt64 = 1
  private var nextRequestID: UInt64 = 1

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  init(
    path: String, snapshot: StateSnapshot, latency: LatencyMonitor, mailbox: MainMailbox,
    configFile: ConfigFile
  ) {
    self.configFile = configFile
    self.path = path
    self.snapshot = snapshot
    self.latency = latency
    self.mailbox = mailbox
  }

  nonisolated func start() {
    queue.async { [self] in assumeIsolated { $0.listen() } }
  }

  nonisolated func stop() {
    queue.async { [self] in assumeIsolated { $0.shutDown() } }
  }

  nonisolated func reply(_ id: RequestID, _ result: CommandResult) {
    queue.async { [self] in assumeIsolated { $0.deliver(result, for: id) } }
  }

  nonisolated func broadcast(_ change: StateChange) {
    queue.async { [self] in assumeIsolated { $0.publish(change) } }
  }

  private func listen() {
    guard let address = UnixSocket.address(path: path) else {
      Diagnostics.ipc.error("Socket path is too long: \(self.path, privacy: .public)")
      return
    }
    if FileManager.default.fileExists(atPath: path) {
      guard !isServed(at: address) else {
        Diagnostics.ipc.error(
          "Another hitagi already listens on \(self.path, privacy: .public)")
        return
      }
      unlink(path)
    }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else {
      Diagnostics.ipc.error(
        "socket() failed: \(String(cString: strerror(errno)), privacy: .public)")
      return
    }
    let bound = UnixSocket.withSocketAddress(address) { bind(descriptor, $0, $1) }
    guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(descriptor, 16) == 0 else {
      Diagnostics.ipc.error(
        "Cannot listen on \(self.path, privacy: .public): \(String(cString: strerror(errno)), privacy: .public)"
      )
      Darwin.close(descriptor)
      return
    }
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
    source.setEventHandler { [weak self] in self?.assumeIsolated { $0.acceptConnections() } }
    source.setCancelHandler { Darwin.close(descriptor) }
    source.resume()
    listener = source
    Diagnostics.ipc.info("Listening on \(self.path, privacy: .public)")
  }

  private func isServed(at address: sockaddr_un) -> Bool {
    let probe = socket(AF_UNIX, SOCK_STREAM, 0)
    guard probe >= 0 else { return false }
    defer { Darwin.close(probe) }
    return UnixSocket.withSocketAddress(address) { connect(probe, $0, $1) } == 0
  }

  private func shutDown() {
    guard let listener else { return }
    listener.cancel()
    self.listener = nil
    unlink(path)
    for id in connections.keys.sorted() {
      close(id)
    }
  }

  private func acceptConnections() {
    guard let listener else { return }
    while true {
      let descriptor = accept(Int32(listener.handle), nil, nil)
      guard descriptor >= 0 else {
        if errno == EINTR { continue }
        return
      }
      var uid: uid_t = 0
      var gid: gid_t = 0
      guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid() else {
        Darwin.close(descriptor)
        continue
      }
      _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
      var enabled: Int32 = 1
      setsockopt(
        descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
      register(descriptor)
    }
  }

  private func register(_ descriptor: Int32) {
    let id = nextConnectionID
    nextConnectionID += 1
    let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
    let writer = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
    reader.setEventHandler { [weak self] in self?.assumeIsolated { $0.readable(id) } }
    writer.setEventHandler { [weak self] in self?.assumeIsolated { $0.flush(id) } }
    let cancelled: @Sendable () -> Void = { [weak self] in
      self?.assumeIsolated { $0.sourceCancelled(id) }
    }
    reader.setCancelHandler(handler: cancelled)
    writer.setCancelHandler(handler: cancelled)
    connections[id] = Connection(descriptor: descriptor, reader: reader, writer: writer)
    reader.resume()
  }

  private func readable(_ id: UInt64) {
    guard let connection = connections[id] else { return }
    var buffer = [UInt8](repeating: 0, count: 16 * 1024)
    while true {
      let count = read(connection.descriptor, &buffer, buffer.count)
      if count > 0 {
        connection.decoder.append(buffer[..<count])
      } else if count < 0, errno == EINTR {
        continue
      } else if count < 0, errno == EAGAIN {
        break
      } else {
        close(id)
        return
      }
    }
    do {
      while connections[id] != nil, let frame = try connection.decoder.next() {
        handle(frame, from: id)
      }
    } catch {
      finish(id, IPCResponse(stderr: "Request is too large\n", exitCode: 2))
    }
  }

  private func handle(_ frame: Data, from id: UInt64) {
    guard let request = try? JSONDecoder().decode(IPCRequest.self, from: frame) else {
      finish(id, IPCResponse(stderr: "Malformed request\n", exitCode: 2))
      return
    }
    guard request.version == IPC.protocolVersion else {
      finish(
        id,
        IPCResponse(
          stderr: "hitagi-cli speaks protocol \(request.version), hitagi speaks "
            + "\(IPC.protocolVersion); use the hitagi-cli that came with this hitagi\n",
          exitCode: 2
        )
      )
      return
    }
    let action: IPCAction
    do {
      action = try IPCAction(arguments: request.arguments)
    } catch {
      finish(id, IPCResponse(stderr: error.message + "\n", exitCode: 2))
      return
    }
    switch action {
    case .commands(let commands):
      let requestID = RequestID(rawValue: nextRequestID)
      nextRequestID += 1
      pendingReplies[requestID] = id
      mailbox.post(
        .command(
          CommandRequest(
            id: requestID,
            commands: commands,
            window: request.windowID.map(WindowID.init(rawValue:))
          )))
    case .query(let query, let json):
      let output = QueryRenderer.render(query, state: snapshot.current, json: json)
      finish(id, IPCResponse(stdout: output, exitCode: 0))
    case .latency(let json, let resets):
      let output = QueryRenderer.render(latency.summaries(resetting: resets), json: json)
      finish(id, IPCResponse(stdout: output, exitCode: 0))
    case .subscribe(let json):
      connections[id]?.subscription = json
    case .config(.show):
      finish(id, configChanges())
    case .config(.defaults):
      finish(id, IPCResponse(stdout: Config.defaultTOML, exitCode: 0))
    case .config(.preset(let name)):
      if let text = configFile.preset(named: name) {
        finish(id, IPCResponse(stdout: text, exitCode: 0))
      } else {
        finish(id, IPCResponse(stderr: "Unknown preset '\(name)'\n", exitCode: 1))
      }
    case .help:
      finish(id, IPCResponse(stdout: IPCAction.usage, exitCode: 0))
    case .version:
      finish(id, IPCResponse(stdout: "protocol \(IPC.protocolVersion)\n", exitCode: 0))
    }
  }

  private func configChanges() -> IPCResponse {
    switch configFile.load(configFile.read()) {
    case .missing:
      IPCResponse(
        stdout:
          "# There is no \(configFile.displayPath): hitagi runs on preset \(Config.defaultPreset).\n",
        exitCode: 0)
    case .failed(let message):
      IPCResponse(stderr: message + "\n", exitCode: 1)
    case .decoded(let decoded, let errors):
      IPCResponse(
        stdout: decoded.renderChanges(fileName: configFile.url.lastPathComponent),
        stderr: errors.map { $0 + "\n" }.joined(), exitCode: errors.isEmpty ? 0 : 1)
    }
  }

  private func deliver(_ result: CommandResult, for requestID: RequestID) {
    guard let id = pendingReplies.removeValue(forKey: requestID) else { return }
    switch result {
    case .success:
      finish(id, IPCResponse(exitCode: 0))
    case .failure(let message):
      finish(id, IPCResponse(stderr: message + "\n", exitCode: 1))
    }
  }

  private func publish(_ change: StateChange) {
    for (id, connection) in connections.sorted(by: { $0.key < $1.key }) {
      guard let json = connection.subscription else { continue }
      guard connection.outgoing.count < Self.subscriberBufferLimit else {
        close(id)
        continue
      }
      send(IPCResponse(stdout: QueryRenderer.lines(for: change, json: json)), to: id)
    }
  }

  private func finish(_ id: UInt64, _ response: IPCResponse) {
    connections[id]?.closesWhenFlushed = true
    send(response, to: id)
  }

  private func send(_ response: IPCResponse, to id: UInt64) {
    guard let connection = connections[id],
      let payload = try? JSONEncoder().encode(response)
    else { return }
    connection.outgoing += Frame.encode(payload)
    flush(id)
  }

  private func flush(_ id: UInt64) {
    guard let connection = connections[id] else { return }
    while !connection.outgoing.isEmpty {
      let written = connection.outgoing.withUnsafeBytes {
        write(connection.descriptor, $0.baseAddress, $0.count)
      }
      if written > 0 {
        connection.outgoing.removeFirst(written)
      } else if written < 0, errno == EINTR {
        continue
      } else if written < 0, errno == EAGAIN {
        if !connection.isWriterResumed {
          connection.isWriterResumed = true
          connection.writer.resume()
        }
        return
      } else {
        close(id)
        return
      }
    }
    if connection.isWriterResumed {
      connection.isWriterResumed = false
      connection.writer.suspend()
    }
    if connection.closesWhenFlushed {
      close(id)
    }
  }

  private func close(_ id: UInt64) {
    guard let connection = connections.removeValue(forKey: id) else { return }
    pendingReplies = pendingReplies.filter { $0.value != id }
    if !connection.isWriterResumed {
      connection.writer.resume()
    }
    connection.writer.cancel()
    connection.reader.cancel()
    cancelling[id] = connection
  }

  private func sourceCancelled(_ id: UInt64) {
    guard let connection = cancelling[id] else { return }
    connection.openSources -= 1
    if connection.openSources == 0 {
      Darwin.close(connection.descriptor)
      cancelling[id] = nil
    }
  }
}
