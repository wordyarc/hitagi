import Foundation
import HitagiCore
import Testing

@testable import HitagiPlatform

struct ConfigFileTests {
  private let directory = FileManager.default.temporaryDirectory
    .appending(path: "hitagi-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

  private func file(containing data: Data) throws -> ConfigFile {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(path: "hitagi.toml")
    try data.write(to: url)
    return ConfigFile(url: url)
  }

  @Test func missingFileLoadsDefaults() {
    #expect(
      ConfigFile(url: directory.appending(path: "hitagi.toml")).load() == .configLoaded(.default))
  }

  @Test func fileIsParsed() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    var expected = Config.default
    expected.innerGap = 2
    #expect(try file(containing: Data("inner-gap = 2\n".utf8)).load() == .configLoaded(expected))
  }

  @Test func errorsNameTheFileAndThePosition() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = try file(containing: Data("inner-gap = true\n".utf8))
    #expect(
      config.load() == .configFailed("\(config.displayPath):1:13: 'inner-gap' must be a number"))
  }

  @Test func invalidUTF8IsReported() throws {
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = try file(containing: Data([0x61, 0xFF, 0xFE]))
    #expect(config.load() == .configFailed("\(config.displayPath): The file is not valid UTF-8"))
  }

  @Test func defaultLocationFollowsXDG() {
    #expect(
      ConfigFile.defaultURL(environment: ["XDG_CONFIG_HOME": "/tmp/xdg"]).path(
        percentEncoded: false)
        == "/tmp/xdg/hitagi/hitagi.toml")
    #expect(
      ConfigFile.defaultURL(environment: ["XDG_CONFIG_HOME": ""]).path(percentEncoded: false)
        == URL.homeDirectory.appending(path: ".config/hitagi/hitagi.toml").path(
          percentEncoded: false))
  }
}
