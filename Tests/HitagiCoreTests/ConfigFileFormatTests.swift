import Testing

@testable import HitagiCore

struct ConfigFileFormatTests {
  @Test func emptyFileKeepsDefaults() throws {
    #expect(try Config(toml: "") == .default)
  }

  @Test func defaultFileSpellsOutEverySetting() throws {
    let unrelated = Config.blank.with {
      $0.innerGap = 1
      $0.outerGaps = Insets(all: 1)
      $0.defaultOrientation = .vertical
      $0.defaultLayout = .accordion
      $0.accordionPadding = 1
      $0.accordionTabHeight = 1
      $0.minTileWidth = 1
      $0.minTileHeight = 1
      $0.flattensSingleChildContainers.toggle()
      $0.alternatesNestedOrientation.toggle()
      $0.flashesFocus.toggle()
      $0.persistentWorkspaces = ["x"]
      $0.workspaceAssignments = [WorkspaceAssignment(workspace: "x", monitor: .main)]
      $0.modes = [BindingMode(name: Config.mainMode, bindings: [])]
      $0.startupCommands = [.close]
    }
    #expect(try Config(toml: Config.defaultTOML, base: unrelated) == .default)
  }

  @Test func defaultsMatchTheDefaultFile() {
    let config = Config.default
    #expect(config.innerGap == 8)
    #expect(config.outerGaps == Insets(all: 8))
    #expect(config.defaultOrientation == nil)
    #expect(config.defaultLayout == .tiles)
    #expect(config.minTileWidth == 400)
    #expect(config.minTileHeight == 250)
    #expect(config.accordionTabHeight == 24)
    #expect(config.flashesFocus)
    #expect(config.modes.map(\.name) == [Config.mainMode, "service"])
  }

  @Test func everyDigitAndLetterButHJKLSwitchesWorkspaces() {
    let main = Config.default.bindings(in: Config.mainMode)
    var switches: [Key: String] = [:]
    var moves: [Key: String] = [:]
    for binding in main where binding.commands.count == 1 {
      switch (binding.hotkey.modifiers, binding.commands[0]) {
      case (.option, .workspace(.name(let name), _, _)):
        switches[binding.hotkey.key] = name
      case ([.option, .shift], .moveNodeToWorkspace(.name(let name), _, _)):
        moves[binding.hotkey.key] = name
      default:
        break
      }
    }
    let keys = Set(Key.allCases.filter { $0.rawValue.count == 1 }).subtracting([.h, .j, .k, .l])
    #expect(Set(switches.keys) == keys)
    #expect(moves == switches)
    #expect(switches[.digit1] == "1")
    #expect(switches[.digit0] == "10")
    #expect(switches[.f] == "F")
    #expect(main.first { $0.hotkey == Hotkey(.option, .h) }?.commands == [.focus(.left)])
  }

  @Test func settingsOverrideDefaults() throws {
    let config = try Config(
      toml: """
        inner-gap = 4
        outer-gaps = { top = 30, bottom = 0 }
        default-orientation = "vertical"
        default-layout = "accordion"
        accordion-padding = 12.5
        accordion-tab-height = 0
        min-tile-width = 0
        min-tile-height = 120
        flatten-single-child-containers = false
        alternate-nested-orientation = false
        focus-flash = false
        persistent-workspaces = [1, "web"]
        startup-commands = ["exec open -a Terminal; workspace web"]

        [workspace-to-monitor]
        web = "secondary"
        1 = 2
        mail = "DELL"
        """)
    var expected = Config.default
    expected.innerGap = 4
    expected.outerGaps = Insets(top: 30, left: 8, bottom: 0, right: 8)
    expected.defaultOrientation = .vertical
    expected.defaultLayout = .accordion
    expected.accordionPadding = 12.5
    expected.accordionTabHeight = 0
    expected.minTileWidth = 0
    expected.minTileHeight = 120
    expected.flattensSingleChildContainers = false
    expected.alternatesNestedOrientation = false
    expected.flashesFocus = false
    expected.persistentWorkspaces = ["1", "web"]
    expected.startupCommands = [
      .exec("open -a Terminal"),
      .workspace(.name("web"), wrapsAround: false, autoBackAndForth: false),
    ]
    expected.workspaceAssignments = [
      WorkspaceAssignment(workspace: "web", monitor: .secondary),
      WorkspaceAssignment(workspace: "1", monitor: .index(2)),
      WorkspaceAssignment(workspace: "mail", monitor: .name("DELL")),
    ]
    #expect(config == expected)
  }

  @Test func modesReplaceTheDefaultModes() throws {
    let config = try Config(
      toml: """
        [mode.main.binding]
        Alt-Shift-H = "move left"
        cmd-ctrl-leftSquareBracket = ["workspace prev", "mode resize"]
        opt-esc = "close"

        [mode.resize.binding]
        h = "resize width -50"
        enter = "mode main"
        """)
    #expect(
      config.modes == [
        BindingMode(
          name: "main",
          bindings: [
            Keybinding(Hotkey([.option, .shift], .h), [.move(.left)]),
            Keybinding(
              Hotkey([.command, .control], .leftSquareBracket),
              [
                .workspace(.previous, wrapsAround: false, autoBackAndForth: false),
                .mode("resize"),
              ]),
            Keybinding(Hotkey(.option, .escape), [.close]),
          ]),
        BindingMode(
          name: "resize",
          bindings: [
            Keybinding(Hotkey([], .h), [.resize(.width, .by(-50))]),
            Keybinding(Hotkey([], .enter), [.mode("main")]),
          ]),
      ])
  }

  @Test func rulesMatchAndAct() throws {
    let config = try Config(
      toml: """
        [[rule]]
        bundle-id = "com.apple.systempreferences"
        action = "float"

        [[rule]]
        app-name = "Slack"
        title = "^Huddle"
        subrole = "AXStandardWindow"
        action = ["tile", "workspace 9"]
        """)
    #expect(
      config.windowRules == [
        WindowRule(bundleID: "com.apple.systempreferences", actions: [.float]),
        WindowRule(
          appName: "Slack", titlePattern: try TitlePattern("^Huddle"), subrole: "AXStandardWindow",
          actions: [.tile, .moveToWorkspace("9")]),
      ])
  }

  @Test(arguments: [
    ("inner-gapp = 4", 1, 1, "Unknown key 'inner-gapp'"),
    ("inner-gap = \"8\"", 1, 13, "'inner-gap' must be a number"),
    ("inner-gap = -1", 1, 13, "'inner-gap' must not be negative"),
    ("inner-gap = ", 1, 13, "Expected a value"),
    (
      "default-layout = \"grid\"", 1, 18, "'default-layout' must be one of \"tiles\", \"accordion\""
    ),
    ("outer-gaps = { top = 1, middle = 2 }", 1, 25, "Unknown key 'outer-gaps.middle'"),
    (
      "flatten-single-child-containers = 1", 1, 35,
      "'flatten-single-child-containers' must be true or false"
    ),
    (
      "persistent-workspaces = [\"\"]", 1, 26,
      "Workspace names in 'persistent-workspaces' must be non-empty strings"
    ),
    ("startup-commands = \"exec\"", 1, 20, "'exec' needs an argument in 'startup-commands'"),
    (
      "[workspace-to-monitor]\n1 = 0", 2, 5,
      "'workspace-to-monitor.1' must be \"main\", \"secondary\", a monitor name or a number from 1"
    ),
    (
      "[mode.main.binding]\nalt-h = \"focuss left\"", 2, 9,
      "Unknown command 'focuss' in 'mode.main.binding.alt-h'"
    ),
    ("[mode.main.binding]\nalt-h = []", 2, 9, "'mode.main.binding.alt-h' has no commands"),
    (
      "[mode.main.binding]\nalt-hyper-h = \"close\"", 2, 1,
      "Unknown modifier 'hyper' in hotkey 'alt-hyper-h'"
    ),
    ("[mode.main.binding]\nalt-foo = \"close\"", 2, 1, "Unknown key 'foo' in hotkey 'alt-foo'"),
    (
      "[mode.main.binding]\nalt-h = \"close\"\nopt-h = \"close\"", 3, 1,
      "Hotkey 'alt-h' is bound more than once in 'mode.main.binding'"
    ),
    (
      "[mode.main.binding]\nalt-s = \"mode servce\"", 2, 9,
      "Unknown mode 'servce' in 'mode.main.binding.alt-s'"
    ),
    ("[mode.main.bindings]", 1, 12, "Unknown key 'mode.main.bindings'"),
    ("[mode.service.binding]\nesc = \"mode main\"", 1, 2, "Mode 'main' is not defined"),
    ("[[rule]]\nbundle-id = \"x\"", 1, 1, "A rule needs an 'action'"),
    (
      "[[rule]]\naction = \"fly\"", 2, 10,
      "Unknown action 'fly' in 'rule.action': expected float, tile, ignore or workspace <name>"
    ),
    ("rule = \"float\"", 1, 8, "'rule' must be written as [[rule]] tables"),
  ])
  func errorsPointAtTheProblem(_ text: String, _ line: Int, _ column: Int, _ message: String) {
    #expect(throws: ConfigError(line: line, column: column, message: message)) {
      try Config(toml: text)
    }
  }

  @Test func invalidTitlePatternsAreRejected() {
    let error = #expect(throws: ConfigError.self) {
      try Config(toml: "[[rule]]\ntitle = \"(\"\naction = \"float\"")
    }
    #expect(error?.line == 2)
    #expect(error?.column == 9)
    #expect(error?.message.hasPrefix("Invalid regular expression in 'rule.title'") == true)
  }

  @Test func titlePatternsMatchAnywhereUnlessAnchored() throws {
    let anywhere = try TitlePattern("Huddle")
    let anchored = try TitlePattern("^Pre(ferences|fs)$")
    #expect(anywhere.matches("Slack | Huddle with team"))
    #expect(!anywhere.matches("Slack | general"))
    #expect(anchored.matches("Preferences"))
    #expect(!anchored.matches("App Preferences"))
    #expect(try TitlePattern("(?i)huddle").matches("HUDDLE"))
  }

  @Test func errorsDescribeThemselvesLikeCompilers() {
    #expect(ConfigError(line: 2, column: 9, message: "Oops").description == "2:9: Oops")
  }
}

struct HotkeyParsingTests {
  @Test func modifiersAndKeysAreCaseInsensitive() throws {
    #expect(try Hotkey(parsing: "Alt-Shift-H") == Hotkey([.option, .shift], .h))
    #expect(try Hotkey(parsing: "opt-esc") == Hotkey(.option, .escape))
    #expect(try Hotkey(parsing: "return") == Hotkey([], .enter))
  }

  @Test func descriptionsParseBack() throws {
    for key in Key.allCases {
      let hotkey = Hotkey([.command, .control, .option, .shift], key)
      #expect(hotkey.description == "ctrl-alt-shift-cmd-\(key.rawValue)")
      #expect(try Hotkey(parsing: hotkey.description) == hotkey)
    }
  }

  @Test(arguments: [
    ("alt-", HotkeyParseError.missingKey("alt-")),
    ("hyper-h", .unknownModifier("hyper", in: "hyper-h")),
    ("alt-opt-h", .repeatedModifier("opt", in: "alt-opt-h")),
    ("alt-delete", .unknownKey("delete", in: "alt-delete")),
  ])
  func invalidHotkeysAreRejected(_ text: String, _ error: HotkeyParseError) {
    #expect(throws: error) { try Hotkey(parsing: text) }
  }
}

struct ConfigReloadTests {
  private let request = RequestID(rawValue: 7)

  @Test func reloadRepliesOnceTheConfigIsLoaded() {
    var state = CoreState.make()
    let requested = state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    #expect(requested.contains(.reloadConfig))
    #expect(!requested.contains { if case .reply = $0 { true } else { false } })
    let loaded = state.send(.configLoaded(gaplessConfig))
    #expect(loaded.contains(.reply(request, .success)))
    #expect(loaded.contains(.broadcast(.configReloaded(error: nil))))
  }

  @Test func failedReloadKeepsTheConfigAndReportsTheError() {
    var state = CoreState.make()
    state.send(.command(CommandRequest(id: request, commands: [.reloadConfig])))
    let failed = state.send(.configFailed("hitagi.toml:1:1: Unknown key 'x'"))
    #expect(failed.contains(.reply(request, .failure("hitagi.toml:1:1: Unknown key 'x'"))))
    #expect(failed.contains(.broadcast(.configReloaded(error: "hitagi.toml:1:1: Unknown key 'x'"))))
    #expect(state.config == gaplessConfig)
    #expect(state.configError == "hitagi.toml:1:1: Unknown key 'x'")
    state.send(.configLoaded(gaplessConfig))
    #expect(state.configError == nil)
  }

  @Test func failingCommandsReplyAtOnce() {
    var state = CoreState.make()
    let effects = state.send(
      .command(CommandRequest(id: request, commands: [.mode("missing"), .reloadConfig])))
    #expect(effects.contains(.reply(request, .failure("Unknown mode 'missing'"))))
    #expect(!effects.contains(.reloadConfig))
  }

  @Test func brokenConfigAtStartupFallsBackToDefaults() {
    var state = CoreState()
    let effects = state.send(.configFailed("broken"))
    #expect(
      effects.contains(
        .registerHotkeys(Config.default.bindings(in: Config.mainMode).map(\.hotkey))))
  }
}
