import Foundation
import HitagiCore
import Testing

@testable import HitagiConfig

struct ConfigLoadingTests {
  private func load(_ text: String, presets: [String: Data] = [:]) -> Event {
    load(Data(text.utf8), presets: presets)
  }

  private func load(_ data: Data, presets: [String: Data] = [:]) -> Event {
    ConfigFiles(contents: .data(data), presets: presets)
      .load(path: "/tmp/hitagi/hitagi.toml", presetsDirectory: "/tmp/hitagi/presets").event
  }

  @Test func missingFileLoadsDefaults() {
    let load = ConfigFiles(contents: .missing).load(path: "/tmp/x.toml", presetsDirectory: "/tmp")
    #expect(load.event == .configLoaded(.default))
  }

  @Test func unreadableFileNamesThePath() {
    let load = ConfigFiles(contents: .unreadable("Is a directory"))
      .load(path: "/tmp/hitagi.toml", presetsDirectory: "/tmp/presets")
    #expect(load.event == .configFailed("/tmp/hitagi.toml: Is a directory"))
  }

  @Test func badSettingsAreSkippedAndNamed() {
    #expect(
      load("gaps = true\n[layout]\ndefault = \"x\"\n")
        == .configLoaded(
          .default,
          errors: [
            "/tmp/hitagi/hitagi.toml:1:8: 'gaps' must be a number or a table of inner and outer",
            "/tmp/hitagi/hitagi.toml:3:11: 'layout.default' must be one of \"dwindle\", \"master\", \"tree\", \"scroll\"",
          ]))
  }

  @Test func brokenSyntaxRejectsTheFile() {
    #expect(load("gaps = \n") == .configFailed("/tmp/hitagi/hitagi.toml:1:8: Expected a value"))
  }

  @Test func presetErrorsNameThePresetFile() throws {
    var expected = try Config.decode(toml: "preset = \"own\"", presets: ["own": ""]).config
    expected.innerGap = 1
    expected.outerGaps = Insets(all: 1)
    #expect(
      load(
        "preset = \"mine\"\n",
        presets: ["mine": Data("gaps = 1\ninner-gap = 1\n".utf8), "broken": Data([0xFF])])
        == .configLoaded(
          expected,
          errors: [
            "/tmp/hitagi/presets/broken.toml: The file is not valid UTF-8",
            "/tmp/hitagi/presets/mine.toml:2:1: Unknown key 'inner-gap'",
          ]))
  }

  @Test func invalidUTF8IsReported() {
    #expect(
      load(Data([0x61, 0xFF, 0xFE]))
        == .configFailed("/tmp/hitagi/hitagi.toml: The file is not valid UTF-8"))
  }
}
