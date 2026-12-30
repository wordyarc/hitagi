import Foundation
import HitagiCore
import Testing

@testable import HitagiConfig

private enum Outcome: Equatable {
  case missing
  case failed(ConfigError)
  case loaded(Config, errors: [ConfigError])

  init(_ load: ConfigLoad) {
    switch load {
    case .missing: self = .missing
    case .failed(let error): self = .failed(error)
    case .decoded(let decoded, let errors): self = .loaded(decoded.config, errors: errors)
    }
  }
}

private func error(_ file: String, _ line: Int, _ column: Int, _ message: String) -> ConfigError {
  ConfigError(
    file: file, position: ConfigError.Position(line: line, column: column), message: message)
}

struct ConfigLoadingTests {
  private let path = "/tmp/hitagi/hitagi.toml"

  private func load(_ text: String, presets: [String: Data] = [:]) -> Outcome {
    load(Data(text.utf8), presets: presets)
  }

  private func load(_ data: Data, presets: [String: Data] = [:]) -> Outcome {
    Outcome(
      ConfigSources(contents: .data(data), presets: presets)
        .load(path: path, presetsDirectory: "/tmp/hitagi/presets"))
  }

  @Test func missingFileIsReportedAsMissing() {
    let load = ConfigSources(contents: .missing).load(path: "/tmp/x.toml", presetsDirectory: "/tmp")
    #expect(Outcome(load) == .missing)
  }

  @Test func unreadableFileNamesThePath() {
    let load = ConfigSources(contents: .unreadable("Is a directory"))
      .load(path: "/tmp/hitagi.toml", presetsDirectory: "/tmp/presets")
    #expect(
      Outcome(load) == .failed(ConfigError(file: "/tmp/hitagi.toml", message: "Is a directory")))
  }

  @Test func badSettingsAreSkippedAndLocated() {
    #expect(
      load("gaps = true\n[layout]\ndefault = \"x\"\n")
        == .loaded(
          .default,
          errors: [
            error(path, 1, 8, "'gaps' must be a number or a table of inner and outer"),
            error(
              path, 3, 11,
              "'layout.default' must be one of \"dwindle\", \"bsp\", \"master-stack\", \"tree\", \"scroll\""
            ),
          ]))
  }

  @Test func brokenSyntaxRejectsTheFile() {
    #expect(load("gaps = \n") == .failed(error(path, 1, 8, "Expected a value")))
  }

  @Test func presetErrorsNameThePresetFile() throws {
    var expected = try Config.decode(toml: "preset = \"own\"", presets: ["own": ""]).config
    expected.innerGap = 1
    expected.outerGaps = Insets(all: 1)
    #expect(
      load(
        "preset = \"mine\"\n",
        presets: ["mine": Data("gaps = 1\ninner-gap = 1\n".utf8), "broken": Data([0xFF])])
        == .loaded(
          expected,
          errors: [
            ConfigError(
              file: "/tmp/hitagi/presets/broken.toml", message: "The file is not valid UTF-8"),
            error("/tmp/hitagi/presets/mine.toml", 2, 1, "Unknown key 'inner-gap'"),
          ]))
  }

  @Test func invalidUTF8IsReported() {
    #expect(
      load(Data([0x61, 0xFF, 0xFE]))
        == .failed(ConfigError(file: path, message: "The file is not valid UTF-8")))
  }
}
