import AppKit
import HitagiConfig
import HitagiCore
import HitagiPlatform

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("hitagi: \(message)\n".utf8))
  exit(2)
}

var options = WindowManager.Options()
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
  switch argument {
  case "--observe-only":
    options.observesOnly = true
  case "--record":
    guard let path = arguments.next() else { fail("--record needs a file path") }
    options.recordingURL = URL(filePath: path)
  case "--config":
    guard let path = arguments.next() else { fail("--config needs a file path") }
    options.configURL = URL(filePath: path)
  case WindowRecovery.argument:
    WindowRecovery.runHelper()
  case "--print-default-config":
    print(Config.defaultTOML, terminator: "")
    exit(0)
  default:
    FileHandle.standardError.write(Data("hitagi: ignoring unknown argument '\(argument)'\n".utf8))
  }
}

let delegate = AppDelegate(options: options)
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
