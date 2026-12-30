import Foundation
import HitagiCore
import HitagiIPC
import Testing

@testable import HitagiPlatform

struct IPCFrameTests {
  @Test func framesSurviveArbitrarySplits() throws {
    let payloads = [Data("first".utf8), Data(), Data(repeating: 7, count: 70_000)]
    let stream = payloads.map(IPCFrame.encode).reduce(Data(), +)
    for chunkSize in [1, 3, 4096, stream.count] {
      var decoder = IPCFrameDecoder()
      var decoded: [Data] = []
      var offset = 0
      while offset < stream.count {
        let end = min(offset + chunkSize, stream.count)
        decoder.append(stream[offset..<end])
        offset = end
        while let frame = try decoder.next() {
          decoded.append(frame)
        }
      }
      #expect(decoded == payloads)
    }
  }

  @Test func oversizedFramesAreRejected() {
    var decoder = IPCFrameDecoder()
    decoder.append(withUnsafeBytes(of: UInt32(IPCFrame.maximumLength + 1).bigEndian) { Array($0) })
    let error = #expect(throws: IPCFrameDecoder.TooLarge.self) { try decoder.next() }
    #expect(error?.length == IPCFrame.maximumLength + 1)
  }

  @Test func socketPathHonoursTheEnvironment() {
    #expect(IPC.socketPath(environment: [IPC.socketPathVariable: "/tmp/x.sock"]) == "/tmp/x.sock")
    let path = IPC.socketPath(environment: [:])
    #expect(path.hasSuffix("/" + IPC.socketName))
    #expect(UnixSocket.address(path: path) != nil)
    #expect(UnixSocket.address(path: String(repeating: "a", count: 200)) == nil)
  }
}

struct IPCActionTests {
  @Test func plainArgumentsAreOneCommand() throws {
    #expect(try IPCAction(arguments: ["focus", "left"]) == .commands([.focus(.left)]))
    #expect(try IPCAction(arguments: ["dispatch", "focus", "left"]) == .commands([.focus(.left)]))
  }

  @Test func batchesAreParsedAsScripts() throws {
    #expect(
      try IPCAction(arguments: ["--batch", "focus left; close"])
        == .commands([.focus(.left), .close]))
    #expect(
      try IPCAction(arguments: ["dispatch", "--batch", "close"]) == .commands([.close]))
  }

  @Test func queriesAndSubscriptions() throws {
    #expect(try IPCAction(arguments: ["query", "windows"]) == .query(.windows, json: false))
    #expect(
      try IPCAction(arguments: ["query", "monitors", "--json"]) == .query(.monitors, json: true))
    #expect(try IPCAction(arguments: ["events", "-j"]) == .subscribe(json: true))
    #expect(try IPCAction(arguments: ["reload"]) == .commands([.reloadConfig]))
    #expect(try IPCAction(arguments: ["config", "show"]) == .config(.show))
    #expect(try IPCAction(arguments: ["config", "defaults"]) == .config(.defaults))
    #expect(try IPCAction(arguments: ["config", "preset", "dwm"]) == .config(.preset("dwm")))
    #expect(throws: IPCAction.UsageError.self) { try IPCAction(arguments: ["config"]) }
    #expect(throws: IPCAction.UsageError.self) {
      try IPCAction(arguments: ["config", "preset"])
    }
    #expect(throws: IPCAction.UsageError(message: "No command")) {
      try IPCAction(arguments: [])
    }
  }

  @Test func latencyReportsAreDebugActions() throws {
    #expect(
      try IPCAction(arguments: ["debug", "latency"]) == .latency(json: false, resets: false))
    #expect(
      try IPCAction(arguments: ["debug", "latency", "--reset", "-j"])
        == .latency(json: true, resets: true))
    #expect(throws: IPCAction.UsageError(message: "debug needs a subject")) {
      try IPCAction(arguments: ["debug"])
    }
    #expect(throws: IPCAction.UsageError(message: "Unknown debug subject 'memory'")) {
      try IPCAction(arguments: ["debug", "memory"])
    }
    #expect(throws: IPCAction.UsageError(message: "Unexpected arguments: --verbose")) {
      try IPCAction(arguments: ["debug", "latency", "--verbose"])
    }
  }

  @Test func mistakesAreExplained() {
    #expect(throws: IPCAction.UsageError(message: "Unknown query 'clients'")) {
      try IPCAction(arguments: ["query", "clients"])
    }
    #expect(throws: IPCAction.UsageError(message: "Unknown command 'fly'")) {
      try IPCAction(arguments: ["fly", "away"])
    }
  }
}

struct QueryRendererTests {
  let pid = ProcessID(rawValue: 7)
  let monitor = Monitor(
    id: MonitorID(rawValue: "uuid"),
    name: "Studio Display",
    frame: Rect(x: 0, y: 0, width: 1000, height: 600),
    visibleFrame: Rect(x: 0, y: 25, width: 1000, height: 575),
    isMain: true
  )

  func state() -> CoreState {
    var state = CoreState(config: .blank)
    _ = reduce(&state, .monitorsChanged([monitor]))
    _ = reduce(&state, .appLaunched(App(pid: pid, bundleID: "com.example", name: "Example")))
    _ = reduce(
      &state,
      .appSnapshot(
        pid,
        [
          WindowInfo(
            id: WindowID(rawValue: 2), pid: pid, title: "Notes",
            frame: Rect(x: 10, y: 40, width: 300, height: 200))
        ]))
    return state
  }

  @Test func workspacesDescribeTheirLayoutAndWindows() {
    #expect(
      QueryRenderer.render(.workspaces, state: state(), json: false)
        == "1 * on Studio Display (tree, 1 windows)\n")
  }

  @Test func workspacesAreListedInNaturalOrder() {
    var config = Config.blank
    config.workspaces = ["web", "10", "2"].map {
      WorkspaceSettings(name: WorkspaceName(rawValue: $0), isPersistent: true)
    }
    var state = CoreState(config: config)
    _ = reduce(&state, .configLoaded(config))
    _ = reduce(&state, .monitorsChanged([monitor]))
    let names = QueryRenderer.render(.workspaces, state: state, json: false)
      .split(separator: "\n").map { $0.split(separator: " ")[0] }
    #expect(names == ["2", "10", "web"])
  }

  @Test func windowsMentionAppAndWorkspace() {
    #expect(
      QueryRenderer.render(.windows, state: state(), json: false)
        == "2 Example [1] \"Notes\"\n")
  }

  @Test func jsonOutputIsDecodable() throws {
    let output = QueryRenderer.render(.monitors, state: state(), json: true)
    let monitors = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [[String: Any]]
    #expect(monitors?.first?["name"] as? String == "Studio Display")
    #expect(monitors?.first?["workspace"] as? String == "1")
  }

  @Test func eventLines() {
    #expect(QueryRenderer.lines(for: .workspaceFocused("2"), json: false) == "workspace>>2\n")
    #expect(QueryRenderer.lines(for: .windowFocused(nil), json: false) == "window>>\n")
    #expect(
      QueryRenderer.lines(for: .configReloaded(errors: []), json: false) == "config>>loaded\n")
    #expect(
      QueryRenderer.lines(
        for: .configReloaded(errors: [
          ConfigError(
            file: "a.toml", position: ConfigError.Position(line: 1, column: 1), message: "Oops"),
          ConfigError(file: "b.toml", message: "Unreadable"),
        ]), json: false)
        == "config-error>>a.toml:1:1: Oops\nconfig-error>>b.toml: Unreadable\n")
    #expect(QueryRenderer.lines(for: .enabledChanged(false), json: false) == "enabled>>false\n")
  }

  @Test(arguments: [
    (StateChange.workspaceFocused("2"), #"{"event":"workspace","workspace":"2"}"#),
    (.windowFocused(WindowID(rawValue: 5)), #"{"event":"window","window":5}"#),
    (.windowFocused(nil), #"{"event":"window","window":null}"#),
    (.modeChanged("resize"), #"{"event":"mode","mode":"resize"}"#),
    (.enabledChanged(false), #"{"enabled":false,"event":"enabled"}"#),
    (.configReloaded(errors: []), #"{"errors":[],"event":"config"}"#),
    (
      .configReloaded(errors: [
        ConfigError(
          file: "a.toml", position: ConfigError.Position(line: 1, column: 2), message: "Oops")
      ]),
      #"{"errors":[{"file":"a.toml","message":"Oops","position":{"column":2,"line":1}}],"event":"config"}"#
    ),
  ])
  func jsonEventsCarryTypedValues(_ change: StateChange, _ line: String) {
    #expect(QueryRenderer.lines(for: change, json: true) == line + "\n")
  }

  @Test func jsonQueriesKeepTheirShape() {
    let state = state()
    let window = """
          "app" : "Example",
          "frame" : {
            "height" : 575,
            "width" : 1000,
            "x" : 0,
            "y" : 25
          },
          "id" : 2,
          "isFloating" : false,
          "isFullscreen" : false,
          "isMinimized" : false,
          "pid" : 7,
          "title" : "Notes",
          "workspace" : "1"
      """
    let expected: [(Query, String)] = [
      (
        .workspaces,
        """
        [
          {
            "isFocused" : true,
            "isVisible" : true,
            "layout" : "tree",
            "monitor" : "uuid",
            "name" : "1",
            "windows" : [
              2
            ]
          }
        ]
        """
      ),
      (.windows, "[\n  {\n" + window + "\n  }\n]"),
      (
        .monitors,
        """
        [
          {
            "frame" : {
              "height" : 600,
              "width" : 1000,
              "x" : 0,
              "y" : 0
            },
            "id" : "uuid",
            "isMain" : true,
            "name" : "Studio Display",
            "visibleFrame" : {
              "height" : 575,
              "width" : 1000,
              "x" : 0,
              "y" : 25
            },
            "workspace" : "1"
          }
        ]
        """
      ),
      (.focused, "{\n  \"window\" : {\n" + window + "\n  },\n  \"workspace\" : \"1\"\n}"),
      (.mode, "{\n  \"mode\" : \"main\"\n}"),
      (
        .apps,
        """
        [
          {
            "bundleID" : "com.example",
            "isHidden" : false,
            "isResponsive" : true,
            "name" : "Example",
            "pid" : 7
          }
        ]
        """
      ),
    ]
    #expect(Set(expected.map(\.0)) == Set(Query.allCases))
    for (query, json) in expected {
      #expect(QueryRenderer.render(query, state: state, json: true) == json + "\n", "\(query)")
    }
  }
}
