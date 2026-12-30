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

let usage = """
  Usage: hitagi-cli <command> [arguments]

    <command> [arguments]        run a command, e.g. `focus left`, `workspace 2`
    dispatch <command> [args]    the same, spelled like hyprctl
    --batch '<a>; <b>'           run several commands as one batch
    query <what> [--json]        print state: \(Query.allCases.map(\.rawValue).joined(separator: ", "))
    events [--json]              stream workspace, window, mode and pause changes
    debug latency [--json]       print latency percentiles; --reset clears them afterwards
    reload                       reload the config
    config show                  print what your config changes and where each value comes from
    config defaults              print every setting with its default value
    config preset <name>         print a built-in preset or one from your presets directory
    help                         print this help
    version                      print the protocol version

  """

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case nil, "help", "--help", "-h":
  FileHandle.standardOutput.write(Data(usage.utf8))
  exit(0)
case "version", "--version":
  FileHandle.standardOutput.write(Data("protocol \(IPC.protocolVersion)\n".utf8))
  exit(0)
default:
  break
}

let environment = ProcessInfo.processInfo.environment
let path = IPC.socketPath(environment: environment)
let request = IPCRequest(
  arguments: arguments,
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
  writeAll(IPCFrame.encode(try JSONEncoder().encode(request)), to: descriptor)
} catch {
  fail("cannot encode the request: \(error)")
}

var decoder = IPCFrameDecoder()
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
