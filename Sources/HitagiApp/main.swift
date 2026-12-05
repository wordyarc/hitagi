import AppKit
import HitagiPlatform

var options = CoreDriver.Options()
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
  switch argument {
  case "--observe-only":
    options.observesOnly = true
  case "--record":
    guard let path = arguments.next() else {
      FileHandle.standardError.write(Data("hitagi: --record needs a file path\n".utf8))
      exit(2)
    }
    options.recordingURL = URL(filePath: path)
  default:
    FileHandle.standardError.write(Data("hitagi: ignoring unknown argument '\(argument)'\n".utf8))
  }
}

let delegate = AppDelegate(options: options)
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
