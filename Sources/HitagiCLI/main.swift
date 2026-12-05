import Foundation
import HitagiIPC

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("hitagi-cli: \(message)\n".utf8))
  exit(1)
}

func writeAll(_ data: Data, to descriptor: Int32) {
  data.withUnsafeBytes { buffer in
    var offset = 0
    while offset < buffer.count {
      let written = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
      if written > 0 {
        offset += written
      } else if errno != EINTR {
        fail("cannot send the request: \(String(cString: strerror(errno)))")
      }
    }
  }
}

let environment = ProcessInfo.processInfo.environment
let path = IPC.socketPath(environment: environment)
let request = IPCRequest(
  arguments: Array(CommandLine.arguments.dropFirst()),
  windowID: environment[IPC.windowVariable].flatMap { UInt32($0) }
)

guard let address = UnixSocket.address(path: path) else {
  fail("socket path is too long: \(path)")
}
let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
guard descriptor >= 0 else {
  fail("cannot create a socket: \(String(cString: strerror(errno)))")
}
var noSignalOnBrokenPipe: Int32 = 1
setsockopt(
  descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignalOnBrokenPipe, socklen_t(MemoryLayout<Int32>.size))
guard UnixSocket.withSocketAddress(address, { connect(descriptor, $0, $1) }) == 0 else {
  fail("hitagi is not running (nothing listens on \(path))")
}

do {
  writeAll(Frame.encode(try JSONEncoder().encode(request)), to: descriptor)
} catch {
  fail("cannot encode the request: \(error)")
}

var decoder = FrameDecoder()
var buffer = [UInt8](repeating: 0, count: 64 * 1024)
while true {
  do {
    while let frame = try decoder.next() {
      let response = try JSONDecoder().decode(IPCResponse.self, from: frame)
      if !response.stdout.isEmpty {
        FileHandle.standardOutput.write(Data(response.stdout.utf8))
      }
      if !response.stderr.isEmpty {
        FileHandle.standardError.write(Data(response.stderr.utf8))
      }
      if let code = response.exitCode {
        exit(code)
      }
    }
  } catch {
    fail("invalid response from hitagi: \(error)")
  }
  let count = read(descriptor, &buffer, buffer.count)
  if count > 0 {
    decoder.append(buffer[..<count])
  } else if count < 0, errno == EINTR {
    continue
  } else {
    fail("hitagi closed the connection without an answer")
  }
}
