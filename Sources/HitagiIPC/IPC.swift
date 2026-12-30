import Foundation

public enum IPC {
  public static let protocolVersion = 1
  public static let socketPathVariable = "HITAGI_SOCKET"
  public static let windowVariable = "HITAGI_WINDOW_ID"
  public static let socketName = "hitagi.sock"
  public static func socketPath(environment: [String: String]) -> String {
    if let path = environment[socketPathVariable], !path.isEmpty {
      return path
    }
    return (userTemporaryDirectory() as NSString).appendingPathComponent(socketName)
  }

  public static func userTemporaryDirectory() -> String {
    let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
    guard length > 0 else { return NSTemporaryDirectory() }
    var buffer = [CChar](repeating: 0, count: length)
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, length) > 0 else {
      return NSTemporaryDirectory()
    }
    return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
  }
}

public enum Query: String, CaseIterable, Sendable {
  case workspaces
  case windows
  case monitors
  case focused
  case mode
  case apps
}

public struct IPCRequest: Codable, Hashable, Sendable {
  public var version: Int
  public var arguments: [String]
  public var windowID: UInt32?

  public init(arguments: [String], windowID: UInt32? = nil, version: Int = IPC.protocolVersion) {
    self.version = version
    self.arguments = arguments
    self.windowID = windowID
  }
}

public struct IPCResponse: Codable, Hashable, Sendable {
  public var stdout: String
  public var stderr: String
  public var exitCode: Int32?

  public init(stdout: String = "", stderr: String = "", exitCode: Int32? = nil) {
    self.stdout = stdout
    self.stderr = stderr
    self.exitCode = exitCode
  }
}

public enum IPCFrame {
  public static let maximumLength = 1 << 20

  public static func encode(_ payload: Data) -> Data {
    var data = withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) }
    data.append(payload)
    return data
  }
}

public struct IPCFrameDecoder: Sendable {
  public struct TooLarge: Error, Hashable, Sendable {
    public let length: Int
  }

  private var buffer: [UInt8] = []
  private var offset = 0

  public init() {}

  public mutating func append(_ bytes: some Sequence<UInt8>) {
    if offset > 0 {
      buffer.removeFirst(offset)
      offset = 0
    }
    buffer.append(contentsOf: bytes)
  }

  public mutating func next() throws(TooLarge) -> Data? {
    guard buffer.count - offset >= 4 else { return nil }
    let length = buffer[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
    guard length <= IPCFrame.maximumLength else { throw TooLarge(length: length) }
    let start = offset + 4
    guard buffer.count - start >= length else { return nil }
    offset = start + length
    return Data(buffer[start..<offset])
  }
}

public enum UnixSocket {
  public static func address(path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    let bytes = Array(path.utf8)
    guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
      return nil
    }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return address
  }

  public static func withSocketAddress<Result>(
    _ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
  ) -> Result {
    withUnsafePointer(to: address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
  }
}
