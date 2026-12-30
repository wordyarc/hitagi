import Foundation
import HitagiCore
import HitagiIPC

@testable import HitagiPlatform

struct SocketError: Error {
  let code: Int32
}

struct NoReply: Error {}

final class Client {
  private let descriptor: Int32
  private var decoder = IPCFrameDecoder()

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

  func send(_ arguments: [String], window: UInt32? = nil, version: Int = IPC.protocolVersion)
    throws
  {
    let request = IPCRequest(arguments: arguments, windowID: window, version: version)
    try send(bytes: IPCFrame.encode(try JSONEncoder().encode(request)))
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

func settle(_ server: isolated IPCServer) {
  server.preconditionIsolated()
}

func subscribe(_ client: Client, to server: IPCServer) async throws {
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
