import Foundation
import HitagiCore
import Testing

@testable import HitagiConfig

struct CodingTests {
  @Test(arguments: [
    Event.windowFrameObserved(
      window(1), Rect(x: 1, y: 2, width: 3, height: 4), afterRevision: Revision(rawValue: 7)),
    .appSnapshot(pid, [info(1), info(2, subrole: "AXDialog")]),
    .focusObserved(pid, nil, afterRevision: .initial),
    .monitorsChanged([mainMonitor, rightMonitor]),
    .hotkeyPressed(Hotkey([.option, .shift], .h)),
    .command(
      CommandRequest(
        id: RequestID(rawValue: 3),
        commands: try! Command.parse(
          "workspace --wrap-around next; orientation vertical; layout master; master-size +5%;"
            + " master-count 2; exec open .")
      )),
    .mouseButtonChanged(isPressed: true, location: Point(x: 5, y: 6)),
    .secureInputChanged(isEnabled: true),
    .configFailed(
      ConfigError(
        file: "~/.config/hitagi/hitagi.toml", position: ConfigError.Position(line: 3, column: 7),
        message: "Expected a value")),
  ])
  func eventsSurviveJSON(_ event: Event) throws {
    let data = try JSONEncoder().encode(event)
    #expect(try JSONDecoder().decode(Event.self, from: data) == event)
  }

  @Test func configSurvivesJSON() throws {
    let pattern = try TitlePattern("^Prefs")
    let config = Config.default.with {
      $0.workspaces = [
        WorkspaceSettings(name: "web", monitor: .secondary, isPersistent: true, layout: .master)
      ]
      $0.windowRules = [
        WindowRule(bundleID: "com.example", titlePattern: pattern, actions: [.float])
      ]
      $0.startupCommands = [.exec("open -a Notes")]
    }
    let data = try JSONEncoder().encode(Event.configLoaded(config))
    #expect(try JSONDecoder().decode(Event.self, from: data) == .configLoaded(config))
  }

  @Test func titlePatternsEncodeAsTheirSource() throws {
    let pattern = try TitlePattern("^Prefs")
    let data = try JSONEncoder().encode([pattern])
    #expect(String(decoding: data, as: UTF8.self) == #"["^Prefs"]"#)
    #expect(try JSONDecoder().decode([TitlePattern].self, from: data) == [pattern])
    #expect(throws: (any Error).self) {
      try JSONDecoder().decode([TitlePattern].self, from: Data(#"["("]"#.utf8))
    }
  }

  @Test func parseErrorsDescribeTheProblem() {
    #expect(CommandParseError.unknownCommand("fly").description == "Unknown command 'fly'")
    #expect(
      CommandParseError.invalidArgument(command: "focus", argument: "sideways").description
        == "Invalid argument 'sideways' for 'focus'")
  }

  @Test(arguments: [
    (CommandError.paused, "Window management is paused"),
    (.accessibilityNotGranted, "Accessibility permission is not granted"),
    (.suspended, "Window management is suspended"),
    (.noFocusedWindow, "No window is focused"),
    (.noWindow(WindowID(rawValue: 42)), "No window with id 42"),
    (.noWindowToFocus(.floating), "No floating window to focus"),
    (.noWindowToFocus(.tiling), "No tiled window to focus"),
    (.noMonitor, "No such monitor"),
    (.noPreviousWorkspace, "No previous workspace"),
    (.unknownMode("resize"), "Unknown mode 'resize'"),
    (.needsTiledWindow(command: "promote"), "'promote' needs a tiled window"),
    (
      .needsLayout(command: "join-with", layout: .tree, current: .dwindle),
      "'join-with' needs the tree layout; this workspace uses dwindle"
    ),
    (
      .needsSetting(command: "split", setting: "normalize = false in [layout.tree]"),
      "'split' needs normalize = false in [layout.tree]"
    ),
    (
      .unsupported(command: "orientation", layout: .scroll),
      "The scroll layout has no 'orientation'"
    ),
    (
      .configErrors([
        ConfigError(file: "a", position: ConfigError.Position(line: 1, column: 2), message: "x"),
        ConfigError(file: "b", message: "y"),
      ]),
      "a:1:2: x\nb: y"
    ),
  ])
  func commandErrorsDescribeTheProblem(_ error: CommandError, _ text: String) {
    #expect(error.description == text)
  }
}
