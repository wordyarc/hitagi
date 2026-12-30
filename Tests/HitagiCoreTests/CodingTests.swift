import Foundation
import HitagiCore
import Testing

struct CodingTests {
  @Test(arguments: [
    Event.windowFrameObserved(
      window(1), Rect(x: 1, y: 2, width: 3, height: 4), afterRevision: Revision(rawValue: 7)),
    .windowStrayed(window(1), afterRevision: Revision(rawValue: 7)),
    .appSnapshot(pid, [info(1), info(2, subrole: "AXDialog")], unreadable: [window(3)]),
    .focusObserved(pid, nil, afterRevision: .initial),
    .focusObserved(pid, window(9), main: window(1), afterRevision: .initial),
    .monitorsChanging,
    .monitorsChanged([mainMonitor, rightMonitor]),
    .hotkeyPressed(Hotkey([.option, .shift], .h)),
    .command(
      CommandRequest(
        id: RequestID(rawValue: 3),
        commands: [
          .workspace(.relative(.next, wrapsAround: true)), .edit(.orientation([.vertical])),
          .layout([.masterStack, .bsp]), .masterStack(.size(.by(0.05))),
          .masterStack(.count(.to(2))),
          .exec("open ."),
        ])),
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
    let config = gaplessConfig.with {
      $0.workspaces = [
        WorkspaceSettings(
          name: "web", monitor: .secondary, isPersistent: true, layout: .masterStack)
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
    (CommandError.noWindow(WindowID(rawValue: 42)), "No window with id 42"),
    (.noWindowToFocus(.floating), "No floating window to focus"),
    (.noWindowToFocus(.tiling), "No tiled window to focus"),
    (.unknownMode("resize"), "Unknown mode 'resize'"),
    (.needsTiledWindow(command: "promote"), "'promote' needs a tiled window"),
    (
      .needsLayout(command: "master-size", layout: .masterStack, current: .bsp),
      "'master-size' needs the master-stack layout; this workspace uses bsp"
    ),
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
