import Foundation
import HitagiCore
import Testing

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
          "workspace --wrap-around next; layout h_accordion; exec open .")
      )),
    .mouseButtonChanged(isPressed: true, location: Point(x: 5, y: 6)),
    .secureInputChanged(isEnabled: true),
  ])
  func eventsSurviveJSON(_ event: Event) throws {
    let data = try JSONEncoder().encode(event)
    #expect(try JSONDecoder().decode(Event.self, from: data) == event)
  }

  @Test func configSurvivesJSON() throws {
    let pattern = try TitlePattern("^Prefs")
    let config = Config.default.with {
      $0.persistentWorkspaces = ["web"]
      $0.workspaceAssignments = [WorkspaceAssignment(workspace: "web", monitor: .secondary)]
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

  @Test func effectsSurviveJSON() throws {
    var state = CoreState.make(windows: [1, 2])
    let tabbed = gaplessConfig.with {
      $0.minTileWidth = 400
      $0.accordionTabHeight = 24
    }
    var stacked = CoreState.make(config: tabbed, windows: [1, 2])
    let bars = stacked.send(.windowCreated(info(3))).filter {
      if case .showStackBars = $0 { true } else { false }
    }
    #expect(bars.count == 1)
    let effects =
      try state.run("workspace 2") + bars + [
        .reply(RequestID(rawValue: 1), .failure("x")),
        .hotkeyFailed(Hotkey(.option, .h), "No window is focused"),
      ]
    let data = try JSONEncoder().encode(effects)
    #expect(try JSONDecoder().decode([Effect].self, from: data) == effects)
  }

  @Test func parseErrorsDescribeTheProblem() {
    #expect(CommandParseError.unknownCommand("fly").description == "Unknown command 'fly'")
    #expect(
      CommandParseError.invalidArgument(command: "focus", argument: "sideways").description
        == "Invalid argument 'sideways' for 'focus'")
  }
}
