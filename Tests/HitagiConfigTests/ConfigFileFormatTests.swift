import Testing

@testable import HitagiConfig
@testable import HitagiCore

struct ConfigFileFormatTests {
  @Test func emptyFileKeepsDefaults() throws {
    #expect(try Config(toml: "") == .default)
  }

  @Test func withoutAPresetLineHitagiUsesItsOwnPreset() throws {
    #expect(try Config.decode(toml: "").preset == Config.defaultPreset)
    #expect(try Config(toml: "preset = \"hitagi\"") == .default)
    #expect(Config.defaultSettings.modes.isEmpty)
    #expect(Config.default.modes.map(\.name) == [ModeName.main, "service"])
  }

  @Test func yourHitagiPresetReplacesTheBuiltInDefault() throws {
    let config = try Config(toml: "", presets: ["hitagi": "gaps = 1"])
    #expect(config.innerGap == 1)
    #expect(config.modes.isEmpty)
    #expect(config.layout == Config.defaultSettings.layout)
  }

  private static let unrelated = {
    var config = Config.blank
    config.innerGap = 1
    config.outerGaps = Insets(all: 1)
    config.layout = LayoutSettings(
      defaultKind: .tree,
      dwindle: LayoutSettings.Dwindle(placesNewWindowFirst: true),
      bsp: LayoutSettings.BSP(placesNewWindowFirst: true),
      masterStack: LayoutSettings.MasterStack(
        position: .bottom, size: 0.3, count: 3, placesNewWindowInMaster: false),
      tree: LayoutSettings.Tree(orientation: .vertical, normalizes: true),
      scroll: LayoutSettings.Scroll(columnWidth: 0.9, presetColumnWidths: [0.2])
    )
    config.startupCommands = [.close]
    config.menuBar = MenuBarSettings(
      style: .icon, singleMonitorWorkspaces: .allByName, multiMonitorWorkspaces: .visible)
    return config
  }()

  @Test func defaultFileSpellsOutEverySetting() throws {
    #expect(try Config(toml: Config.defaultTOML, base: Self.unrelated) == .defaultSettings)
  }

  @Test func theDefaultsRunEachLayoutAsTheWindowManagerItComesFrom() {
    let base = Config.defaultSettings
    #expect(base.innerGap == 0)
    #expect(base.outerGaps == .zero)
    #expect(base.layout.defaultKind == .dwindle)
    #expect(!base.layout.dwindle.placesNewWindowFirst)
    #expect(!base.layout.bsp.placesNewWindowFirst)
    #expect(
      base.layout.masterStack
        == LayoutSettings.MasterStack(
          position: .left, size: 0.55, count: 1, placesNewWindowInMaster: true))
    #expect(base.layout.tree == LayoutSettings.Tree(orientation: nil, normalizes: false))
    #expect(base.layout.scroll.columnWidth == 0.5)
    #expect(base.workspaces.isEmpty)
    #expect(base.windowRules.isEmpty)
    #expect(
      base.menuBar
        == MenuBarSettings(
          style: .names, singleMonitorWorkspaces: .focused, multiMonitorWorkspaces: .allByMonitor))
  }

  @Test(arguments: MenuBarStyle.allCases)
  func everyMenuBarStyleHasItsOwnName(_ style: MenuBarStyle) throws {
    #expect(try Config(toml: "menu-bar.style = \"\(style.rawValue)\"").menuBar.style == style)
  }

  @Test(arguments: MenuBarWorkspaces.allCases)
  func aStringNamesTheSameWorkspacesWithAnyNumberOfMonitors(_ workspaces: MenuBarWorkspaces)
    throws
  {
    let menuBar = try Config(toml: "menu-bar.workspaces = \"\(workspaces.rawValue)\"").menuBar
    #expect(menuBar.singleMonitorWorkspaces == workspaces)
    #expect(menuBar.multiMonitorWorkspaces == workspaces)
  }

  @Test func aTableSetsEachMonitorCountApartAndKeepsTheOneItLeavesOut() throws {
    let both = try Config(
      toml: """
        [menu-bar]
        workspaces = { single-monitor = "all-by-name", multi-monitor = "visible" }
        """
    ).menuBar
    #expect(both.singleMonitorWorkspaces == .allByName)
    #expect(both.multiMonitorWorkspaces == .visible)
    let one = try Config(toml: "[menu-bar.workspaces]\nmulti-monitor = \"visible\"").menuBar
    #expect(one.singleMonitorWorkspaces == .focused)
    #expect(one.multiMonitorWorkspaces == .visible)
  }

  @Test func yourFileOverridesThePresetsMenuBarOneSettingAtATime() throws {
    let presets = ["mine": "menu-bar = { style = \"icon\", workspaces = \"visible\" }"]
    let table = try Config(
      toml: "preset = \"mine\"\nmenu-bar.workspaces.multi-monitor = \"all-by-monitor\"",
      presets: presets)
    #expect(
      table.menuBar
        == MenuBarSettings(
          style: .icon, singleMonitorWorkspaces: .visible, multiMonitorWorkspaces: .allByMonitor))
    let string = try Config(
      toml: "preset = \"mine\"\nmenu-bar.workspaces = \"all-by-name\"", presets: presets)
    #expect(
      string.menuBar
        == MenuBarSettings(
          style: .icon, singleMonitorWorkspaces: .allByName, multiMonitorWorkspaces: .allByName))
  }

  @Test func changesShowOnlyTheMonitorCountsAStringChanges() throws {
    let decoded = try Config.decode(toml: "menu-bar.workspaces = \"all-by-monitor\"")
    #expect(
      decoded.renderChanges(fileName: "hitagi.toml") == """
        # What hitagi.toml changes on top of preset hitagi. `hitagi-cli config preset hitagi`
        # prints the preset, and `hitagi-cli config defaults` the settings under it.

        [menu-bar.workspaces]
        single-monitor = "all-by-monitor"

        """)
  }

  @Test(arguments: Config.builtInPresets.keys.sorted())
  func builtInPresetsPickTheirGapsAndLayoutThemselves(_ name: String) throws {
    let text = try #require(Config.builtInPresets[name])
    let onTheDefaults = try Config(toml: text, base: .defaultSettings)
    let elsewhere = try Config(toml: text, base: Self.unrelated)
    #expect(elsewhere.innerGap == onTheDefaults.innerGap)
    #expect(elsewhere.outerGaps == onTheDefaults.outerGaps)
    #expect(elsewhere.layout.defaultKind == onTheDefaults.layout.defaultKind)
  }

  @Test(arguments: Config.builtInPresets.keys.sorted())
  func builtInPresetsRestateNothingOfTheDefaultLayouts(_ name: String) throws {
    let defaults = try Config.decode(
      toml: Config.defaultTOML, presets: [Config.defaultPreset: ""]
    ).changes.values
    let preset = try Config.decode(toml: "preset = \"\(name)\"").changes.values
    for (path, value) in preset where path.count == 3 && path[0] == "layout" {
      #expect(value != defaults[path], "\(name) restates \(path.joined(separator: "."))")
    }
  }

  @Test func theTemplateChangesNothing() throws {
    #expect(try Config(toml: Config.templateTOML) == .default)
  }

  @Test(arguments: [
    ("aerospace", LayoutKind.tree, 0.0), ("dwm", .masterStack, 0), ("hitagi", .dwindle, 8),
    ("hyprland", .dwindle, 10), ("i3", .tree, 0), ("niri", .scroll, 16),
  ])
  func builtInPresetsChooseTheirLayoutAndGaps(_ name: String, _ layout: LayoutKind, _ gap: Double)
    throws
  {
    let decoded = try Config.decode(toml: "preset = \"\(name)\"")
    #expect(decoded.errors.isEmpty)
    #expect(decoded.preset == name)
    #expect(decoded.config.layout.defaultKind == layout)
    #expect(decoded.config.innerGap == gap)
    #expect(!decoded.config.bindings(in: ModeName.main).isEmpty)
  }

  @Test(arguments: ["dwm", "hyprland", "i3", "niri"])
  func presetsOfOtherWindowManagersKeepLettersForTyping(_ name: String) throws {
    let config = try Config(toml: "preset = \"\(name)\"")
    for mode in config.modes {
      for binding in mode.bindings {
        for case .workspace(.name(let workspace, _)) in binding.commands {
          #expect(
            Int(workspace.rawValue) != nil, "\(name): \(binding.hotkey) switches to \(workspace)")
        }
      }
    }
  }

  @Test func theDwmPresetBindsDwmKeys() throws {
    let config = try Config(toml: "preset = \"dwm\"")
    let main = config.bindings(in: ModeName.main)
    let commands = { (key: Key) in main.first { $0.hotkey == Hotkey(.option, key) }?.commands }
    #expect(config.layout.masterStack.size == 0.55)
    #expect(config.layout.masterStack.placesNewWindowInMaster)
    #expect(commands(.j) == [.focusInOrder(.next)])
    #expect(commands(.k) == [.focusInOrder(.previous)])
    #expect(commands(.t) == [.layout([.masterStack])])
    #expect(commands(.h) == [.masterStack(.size(.by(-0.05)))])
    #expect(commands(.l) == [.masterStack(.size(.by(0.05)))])
    #expect(commands(.i) == [.masterStack(.count(.by(1)))])
    #expect(commands(.d) == [.masterStack(.count(.by(-1)))])
    #expect(commands(.enter) == [.promote])
    #expect(commands(.comma) == [.focusMonitor(.relative(.previous, wrapsAround: true))])
    #expect(commands(.period) == [.focusMonitor(.relative(.next, wrapsAround: true))])
    let send = main.first { $0.hotkey == Hotkey([.option, .shift], .period) }?.commands
    #expect(
      send == [.moveToMonitor(.relative(.next, wrapsAround: true), focusFollowsWindow: false)])
  }

  @Test func theNiriPresetBindsNiriKeys() throws {
    let main = try Config(toml: "preset = \"niri\"").bindings(in: ModeName.main)
    let commands = { (modifiers: Modifiers, key: Key) in
      main.first { $0.hotkey == Hotkey(modifiers, key) }?.commands
    }
    #expect(commands(.option, .h) == [.focus(.left)])
    #expect(commands([.control, .option], .l) == [.edit(.move(.right))])
    #expect(
      commands([.option, .shift], .l) == [.focusMonitor(.direction(.right))])
    #expect(
      commands([.control, .option], .digit1)
        == [.moveToWorkspace(.name("1"), focusFollowsWindow: true)])
    #expect(
      commands(.option, .u) == [.workspace(.relative(.next))])
    #expect(commands(.option, .leftSquareBracket) == [.scroll(.consumeOrExpel(.left))])
    #expect(commands(.option, .r) == [.scroll(.columnWidth(.preset(.next)))])
    #expect(commands(.option, .minus) == [.scroll(.columnWidth(.share(.by(-0.1))))])
    #expect(commands(.option, .c) == [.scroll(.centerColumn)])
    #expect(commands(.option, .f) == [.scroll(.maximizeColumn(.toggle))])
    #expect(commands(.option, .q) == [.close])
    #expect(commands(.option, .slash) == nil)
  }

  @Test func theHyprlandPresetBindsHyprlandKeys() throws {
    let config = try Config(toml: "preset = \"hyprland\"")
    let main = config.bindings(in: ModeName.main)
    let commands = { (modifiers: Modifiers, key: Key) in
      main.first { $0.hotkey == Hotkey(modifiers, key) }?.commands
    }
    #expect(config.outerGaps == Insets(all: 20))
    #expect(config.layout.masterStack.position == .left)
    #expect(config.layout.masterStack.placesNewWindowInMaster)
    #expect(commands(.option, .left) == [.focus(.left)])
    #expect(commands(.option, .c) == [.close])
    #expect(commands(.option, .v) == [.float(.toggle)])
    #expect(commands(.option, .j) == [.edit(.orientation([.horizontal, .vertical]))])
    #expect(
      commands(.option, .digit0) == [
        .workspace(.name("10"))
      ])
    #expect(
      commands([.option, .shift], .digit1)
        == [.moveToWorkspace(.name("1"), focusFollowsWindow: true)])
    #expect(commands(.option, .h) == nil)
  }

  @Test func theAerospacePresetBindsAerospaceKeys() throws {
    let config = try Config(toml: "preset = \"aerospace\"")
    let main = config.bindings(in: ModeName.main)
    #expect(
      main.first { $0.hotkey == Hotkey(.option, .comma) }?.commands
        == [.tree(.containerLayout([.tabbed, .stacked]))])
    #expect(
      main.first { $0.hotkey == Hotkey(.option, .b) }?.commands
        == [.workspace(.name("B"))])
    #expect(!main.contains { $0.hotkey == Hotkey(.option, .digit0) })
    #expect(
      config.bindings(in: "service").first { $0.hotkey == Hotkey([], .r) }?.commands
        == [.tree(.flatten), .mode(ModeName.main)])
    #expect(config.layout.tree.normalizes)
  }

  @Test func theI3PresetBindsI3Keys() throws {
    let config = try Config(toml: "preset = \"i3\"")
    let main = config.bindings(in: ModeName.main)
    let commands = { (modifiers: Modifiers, key: Key) in
      main.first { $0.hotkey == Hotkey(modifiers, key) }?.commands
    }
    #expect(commands(.option, .left) == [.focus(.left)])
    #expect(commands(.option, .j) == [.focus(.left)])
    #expect(commands(.option, .semicolon) == [.focus(.right)])
    #expect(commands([.option, .shift], .right) == [.edit(.move(.right))])
    #expect(commands(.option, .f) == [.fullscreen(.toggle, keepsOuterGaps: false)])
    #expect(commands([.option, .shift], .q) == [.close])
    #expect(commands(.option, .r) == [.mode("resize")])
    #expect(commands(.option, .h) == [.tree(.split(.horizontal))])
    #expect(commands(.option, .v) == [.tree(.split(.vertical))])
    #expect(commands(.option, .s) == [.tree(.containerLayout([.stacked]))])
    #expect(commands(.option, .w) == [.tree(.containerLayout([.tabbed]))])
    #expect(commands(.option, .a) == [.tree(.focusParent)])
    #expect(!config.layout.tree.normalizes)
    let resize = config.bindings(in: "resize")
    #expect(
      resize.first { $0.hotkey == Hotkey([], .semicolon) }?.commands == [
        .edit(.resize(.width, .by(50)))
      ])
    #expect(
      resize.first { $0.hotkey == Hotkey([], .l) }?.commands == [.edit(.resize(.height, .by(-50)))])
    #expect(resize.first { $0.hotkey == Hotkey([], .escape) }?.commands == [.mode(ModeName.main)])
  }

  @Test func everyDigitAndLetterButHJKLSwitchesWorkspaces() {
    let main = Config.default.bindings(in: ModeName.main)
    var switches: [Key: WorkspaceName] = [:]
    var moves: [Key: WorkspaceName] = [:]
    for binding in main where binding.commands.count == 1 {
      switch (binding.hotkey.modifiers, binding.commands[0]) {
      case (.option, .workspace(.name(let name, _))):
        switches[binding.hotkey.key] = name
      case ([.option, .shift], .moveToWorkspace(.name(let name, _), _)):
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

  @Test func bspHasItsOwnInsertionOrderAndServiceBinding() throws {
    let config = try Config(
      toml: """
        [layout]
        default = "bsp"
        [layout.bsp]
        new-window = "before"
        [workspace.web]
        layout = "master-stack"
        [workspace.mail]
        layout = "bsp"
        """)
    #expect(config.layout.defaultKind == .bsp)
    #expect(config.layout.bsp.placesNewWindowFirst)
    #expect(!config.layout.dwindle.placesNewWindowFirst)
    #expect(config.settings(of: "web")?.layout == .masterStack)
    #expect(config.settings(of: "mail")?.layout == .bsp)
    let service = config.bindings(in: "service")
    #expect(
      service.first { $0.hotkey == Hotkey([], .p) }?.commands == [.layout([.bsp]), .mode(.main)])
    #expect(
      service.first { $0.hotkey == Hotkey([], .m) }?.commands == [
        .layout([.masterStack]), .mode(.main),
      ])
  }

  @Test func settingsOverrideDefaults() throws {
    let config = try Config(
      toml: """
        gaps = { inner = 4, outer = { top = 30, bottom = 0 } }
        startup-commands = ["exec open -a Terminal; workspace web"]
        menu-bar = { style = "icon", workspaces = "all-by-name" }

        [layout]
        default = "master-stack"

        [layout.dwindle]
        new-window = "before"

        [layout.master-stack]
        master-position = "right"
        master-size = "60%"
        master-count = 2
        new-window = "master"

        [layout.tree]
        orientation = "vertical"
        normalize = false

        [layout.scroll]
        column-width = "100%"
        preset-column-widths = ["25%", "100%", "62.5%"]

        [workspace.web]
        monitor = "secondary"
        persistent = true
        layout = "tree"

        [workspace.1]
        monitor = 2
        persistent = true

        [workspace.mail]
        monitor = "DELL"
        """)
    var expected = Config.default
    expected.innerGap = 4
    expected.outerGaps = Insets(top: 30, left: 8, bottom: 0, right: 8)
    expected.layout = LayoutSettings(
      defaultKind: .masterStack,
      dwindle: LayoutSettings.Dwindle(placesNewWindowFirst: true),
      bsp: LayoutSettings.BSP(placesNewWindowFirst: false),
      masterStack: LayoutSettings.MasterStack(
        position: .right, size: 0.6, count: 2, placesNewWindowInMaster: true),
      tree: LayoutSettings.Tree(orientation: .vertical, normalizes: false),
      scroll: LayoutSettings.Scroll(columnWidth: 1, presetColumnWidths: [0.25, 1, 0.625])
    )
    expected.startupCommands = [
      .exec("open -a Terminal"),
      .workspace(.name("web")),
    ]
    expected.menuBar = MenuBarSettings(
      style: .icon, singleMonitorWorkspaces: .allByName, multiMonitorWorkspaces: .allByName)
    expected.workspaces = [
      WorkspaceSettings(name: "web", monitor: .secondary, isPersistent: true, layout: .tree),
      WorkspaceSettings(name: "1", monitor: .index(2), isPersistent: true),
      WorkspaceSettings(name: "mail", monitor: .name("DELL")),
    ]
    #expect(config == expected)
    #expect(config.persistentWorkspaces == ["web", "1"])
  }

  @Test func aSingleGapSetsBothGaps() throws {
    let config = try Config(toml: "gaps = 3")
    #expect(config.innerGap == 3)
    #expect(config.outerGaps == Insets(all: 3))
  }

  @Test func bindingsMergeIntoTheDefaultModes() throws {
    let config = try Config(
      toml: """
        [mode.main.binding]
        Alt-H = "close"
        alt-1 = "unbind"
        cmd-ctrl-leftSquareBracket = ["workspace prev", "mode resize"]

        [mode.resize.binding]
        h = "resize width -50"
        enter = "mode main"
        """)
    let defaults = Config.default.bindings(in: ModeName.main)
    let main = config.bindings(in: ModeName.main)
    #expect(main.count == defaults.count)
    #expect(main.first { $0.hotkey == Hotkey(.option, .h) }?.commands == [.close])
    #expect(main.firstIndex { $0.hotkey == Hotkey(.option, .h) } == 0)
    #expect(!main.contains { $0.hotkey == Hotkey(.option, .digit1) })
    #expect(
      main.last
        == Keybinding(
          Hotkey([.command, .control], .leftSquareBracket),
          [.workspace(.relative(.previous)), .mode("resize")]))
    #expect(config.bindings(in: "service") == Config.default.bindings(in: "service"))
    #expect(
      config.modes.last
        == BindingMode(
          name: "resize",
          bindings: [
            Keybinding(Hotkey([], .h), [.edit(.resize(.width, .by(-50)))]),
            Keybinding(Hotkey([], .enter), [.mode("main")]),
          ]))
  }

  @Test func clearingAModeDropsItsInheritedBindings() throws {
    let config = try Config(
      toml: """
        [mode.main]
        clear-bindings = true

        [mode.main.binding]
        alt-enter = "exec open -a Terminal"
        """)
    #expect(
      config.bindings(in: ModeName.main) == [
        Keybinding(Hotkey(.option, .enter), [.exec("open -a Terminal")])
      ])
    #expect(config.bindings(in: "service") == Config.default.bindings(in: "service"))
  }

  @Test func presetsSitBetweenTheDefaultsAndYourFile() throws {
    let preset = """
      gaps = { inner = 5, outer = 3 }
      [layout]
      default = "tree"
      [mode.main.binding]
      alt-enter = "close"
      [[rule]]
      app-name = "A"
      action = "float"
      """
    let config = try Config(
      toml: """
        preset = "mine"
        gaps = { inner = 2 }
        [mode.main.binding]
        alt-enter = "unbind"
        [[rule]]
        app-name = "B"
        action = "float"
        """,
      presets: ["mine": preset])
    #expect(config.innerGap == 2)
    #expect(config.outerGaps == Insets(all: 3))
    #expect(config.layout.defaultKind == .tree)
    #expect(!config.bindings(in: ModeName.main).contains { $0.hotkey == Hotkey(.option, .enter) })
    #expect(config.windowRules.map(\.appName) == ["A", "B"])
  }

  @Test func yourPresetsReplaceBuiltInOnes() throws {
    let config = try Config(toml: "preset = \"dwm\"", presets: ["dwm": "gaps = 1"])
    #expect(config.layout.defaultKind == .dwindle)
    #expect(config.innerGap == 1)
  }

  @Test func presetErrorsNameThePreset() {
    #expect(
      throws: ConfigDecodingError(
        line: 1, column: 1, message: "Only your own file can set 'preset'", preset: "bad")
    ) {
      try Config(toml: "preset = \"bad\"", presets: ["bad": "preset = \"dwm\""])
    }
    #expect(
      throws: ConfigDecodingError(
        line: 1, column: 1, message: "Unknown key 'inner-gap'", preset: "old")
    ) {
      try Config(toml: "preset = \"old\"", presets: ["old": "inner-gap = 1"])
    }
  }

  @Test func badEntriesAreSkippedWhileTheRestApplies() throws {
    let decoded = try Config.decode(
      toml: """
        gaps = { inner = 2, outer = -1 }
        [layout]
        default = "spiral"
        [layout.master-stack]
        master-size = "60%"
        master-count = 0
        [mode.main.binding]
        alt-e = "unbind"
        alt-h = "focuss left"
        alt-x = "mode nowhere"
        alt-r = "mode resize"
        [mode.resize.binding]
        escape = "mode main"
        [[rule]]
        app-name = "A"
        titel = "x"
        action = "float"
        [[rule]]
        app-name = "B"
        action = "float"
        """)
    let config = decoded.config
    #expect(config.innerGap == 2)
    #expect(config.outerGaps == Config.default.outerGaps)
    #expect(config.layout.defaultKind == .dwindle)
    #expect(config.layout.masterStack.size == 0.6)
    #expect(config.layout.masterStack.count == 1)
    let main = config.bindings(in: ModeName.main)
    #expect(!main.contains { $0.hotkey == Hotkey(.option, .e) })
    #expect(
      main.first { $0.hotkey == Hotkey(.option, .x) }?.commands
        == Config.default.bindings(in: ModeName.main).first { $0.hotkey == Hotkey(.option, .x) }?
        .commands)
    #expect(main.first { $0.hotkey == Hotkey(.option, .h) }?.commands == [.focus(.left)])
    #expect(main.first { $0.hotkey == Hotkey(.option, .r) }?.commands == [.mode("resize")])
    #expect(config.windowRules.map(\.appName) == ["B"])
    #expect(
      decoded.errors.map(\.description) == [
        "1:29: 'gaps.outer' must not be negative",
        "3:11: 'layout.default' must be one of \"dwindle\", \"bsp\", \"master-stack\", \"tree\", \"scroll\"",
        "6:16: 'layout.master-stack.master-count' must be a whole number from 1",
        "9:9: Unknown command 'focuss' in 'mode.main.binding.alt-h'",
        "10:9: Unknown mode 'nowhere' in 'mode.main.binding.alt-x'",
        "16:1: Unknown key 'rule.titel'",
      ])
  }

  @Test func anUnknownPresetFallsBackToTheDefaultOne() throws {
    let decoded = try Config.decode(toml: "preset = \"nope\"\ngaps = 3")
    #expect(decoded.preset == Config.defaultPreset)
    #expect(decoded.config.innerGap == 3)
    #expect(decoded.config.modes == Config.default.modes)
    #expect(
      decoded.errors.map(\.description) == [
        "1:10: Unknown preset 'nope'; the presets are aerospace, dwm, hitagi, hyprland, i3, niri"
      ])
  }

  @Test func aBrokenPresetFallsBackToTheDefaultOne() throws {
    let decoded = try Config.decode(toml: "preset = \"mine\"", presets: ["mine": "gaps = "])
    #expect(decoded.preset == Config.defaultPreset)
    #expect(decoded.config == .default)
    #expect(decoded.errors.map(\.description) == ["1:8: Expected a value in preset 'mine'"])
    let ownDefault = try Config.decode(
      toml: "preset = \"hitagi\"", presets: ["hitagi": "gaps = "])
    #expect(ownDefault.config == .default)
    #expect(ownDefault.errors.map(\.description) == ["1:8: Expected a value in preset 'hitagi'"])
  }

  @Test func changesShowWhatYourFileSetsOnTopOfItsPreset() throws {
    let preset = """
      gaps = 4
      startup-commands = ["workspace 1"]
      [layout]
      default = "master-stack"
      [mode.main.binding]
      alt-enter = "promote"
      alt-x = "close"
      [mode.service.binding]
      escape = "mode main"
      [[rule]]
      app-name = "A"
      action = "float"
      """
    let decoded = try Config.decode(
      toml: """
        preset = "mine"
        startup-commands = []
        menu-bar = { style = "icon", workspaces = { multi-monitor = "visible" } }
        gaps = { inner = 2, outer = { top = 30 } }
        [layout.dwindle]
        new-window = "after"
        [mode.main.binding]
        opt-e = "unbind"
        alt-x = "unbind"
        alt-h = "focus left"
        alt-enter = "exec open -a \\"Visual Studio Code\\""
        [mode.service]
        clear-bindings = true
        [mode.service.binding]
        b = ["balance-sizes", "mode main"]
        [workspace."web dev"]
        layout = "tree"
        [layout.master-stack]
        master-size = "60%"
        [[rule]]
        app-name = "B"
        action = ["float", "workspace 9"]
        """,
      presets: ["mine": preset])
    #expect(
      decoded.renderChanges(fileName: "hitagi.toml") == """
        # What hitagi.toml changes on top of preset mine. `hitagi-cli config preset mine`
        # prints the preset, and `hitagi-cli config defaults` the settings under it.

        preset = "mine"
        startup-commands = []  # over preset mine

        [gaps]
        inner = 2  # over preset mine
        outer = { top = 30, left = 4, bottom = 4, right = 4 }  # over preset mine

        [menu-bar]
        style = "icon"

        [menu-bar.workspaces]
        multi-monitor = "visible"

        [layout.master-stack]
        master-size = "60%"

        [workspace."web dev"]
        layout = "tree"

        [mode.main.binding]
        alt-enter = "exec open -a \\"Visual Studio Code\\""  # over preset mine
        alt-x = "unbind"  # over preset mine
        alt-h = "focus left"

        [mode.service]
        clear-bindings = true

        [mode.service.binding]
        b = ["balance-sizes", "mode main"]

        [[rule]]
        app-name = "B"
        action = ["float", "workspace 9"]

        """)
    let hitagi = try #require(Config.builtInPresets[Config.defaultPreset])
    for text in [Config.templateTOML, hitagi, "preset = \"hitagi\""] {
      #expect(
        try Config.decode(toml: text).renderChanges(fileName: "hitagi.toml")
          == "# hitagi.toml changes nothing: hitagi runs on preset hitagi.\n")
    }
  }

  @Test func aCopyOfTheDefaultsOverridesThePreset() throws {
    #expect(
      try Config.decode(toml: Config.defaultTOML).renderChanges(fileName: "hitagi.toml") == """
        # What hitagi.toml changes on top of preset hitagi. `hitagi-cli config preset hitagi`
        # prints the preset, and `hitagi-cli config defaults` the settings under it.

        [gaps]
        inner = 0  # over preset hitagi
        outer = 0  # over preset hitagi

        [layout.master-stack]
        master-position = "left"  # over preset hitagi
        new-window = "master"  # over preset hitagi

        [layout.tree]
        normalize = false  # over preset hitagi

        """)
  }

  @Test func modesStartEmptyWhenNew() throws {
    let config = try Config(toml: "[mode.resize]\nclear-bindings = true")
    #expect(config.modes.last == BindingMode(name: "resize", bindings: []))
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
    ("inner-gap = 4", 1, 1, "Unknown key 'inner-gap'"),
    ("gaps = { inner = \"8\" }", 1, 18, "'gaps.inner' must be a number"),
    ("gaps = -1", 1, 8, "'gaps' must not be negative"),
    ("gaps = ", 1, 8, "Expected a value"),
    ("gaps = { outer = { top = 1, middle = 2 } }", 1, 29, "Unknown key 'gaps.outer.middle'"),
    ("min-tile-width = 400", 1, 1, "Unknown key 'min-tile-width'"),
    (
      "[layout]\ndefault = \"spiral\"", 2, 11,
      "'layout.default' must be one of \"dwindle\", \"bsp\", \"master-stack\", \"tree\", \"scroll\""
    ),
    (
      "[layout.bsp]\nnew-window = \"first\"", 2, 14,
      "'layout.bsp.new-window' must be one of \"after\", \"before\""
    ),
    (
      "[layout.tree]\norientation = \"diagonal\"", 2, 15,
      "'layout.tree.orientation' must be one of \"auto\", \"horizontal\", \"vertical\""
    ),
    (
      "[layout.master-stack]\nmaster-size = 0.5", 2, 15,
      "'layout.master-stack.master-size' must be a percentage from 5% to 95%, such as \"55%\""
    ),
    (
      "[layout.master-stack]\nmaster-count = 0", 2, 16,
      "'layout.master-stack.master-count' must be a whole number from 1"
    ),
    ("[layout.spiral]", 1, 9, "Unknown key 'layout.spiral'"),
    (
      "[layout.scroll]\ncolumn-width = \"120%\"", 2, 16,
      "'layout.scroll.column-width' must be a percentage from 5% to 100%, such as \"55%\""
    ),
    (
      "[layout.scroll]\npreset-column-widths = []", 2, 24,
      "'layout.scroll.preset-column-widths' must be a non-empty array of percentages, such as [\"50%\", \"100%\"]"
    ),
    (
      "[layout.scroll]\npreset-column-widths = [\"50%\", \"4%\"]", 2, 32,
      "'layout.scroll.preset-column-widths' must be a percentage from 5% to 100%, such as \"55%\""
    ),
    (
      "[workspace.1]\nmonitor = 0", 2, 11,
      "'workspace.1.monitor' must be \"main\", \"secondary\", a monitor name or a number from 1"
    ),
    ("[workspace.web]\npersistent = 1", 2, 14, "'workspace.web.persistent' must be true or false"),
    (
      "preset = \"nope\"", 1, 10,
      "Unknown preset 'nope'; the presets are aerospace, dwm, hitagi, hyprland, i3, niri"
    ),
    (
      "[mode.main]\nclear-bindings = \"yes\"", 2, 18,
      "'mode.main.clear-bindings' must be true or false"
    ),
    ("startup-commands = \"exec\"", 1, 20, "'exec' needs an argument in 'startup-commands'"),
    ("menu-bar = \"monitors\"", 1, 12, "'menu-bar' must be a table"),
    ("[menu-bar]\nshow = \"all\"", 2, 1, "Unknown key 'menu-bar.show'"),
    ("[menu-bar]\nstyle = \"text\"", 2, 9, "'menu-bar.style' must be one of \"names\", \"icon\""),
    (
      "[menu-bar]\nworkspaces = \"all\"", 2, 14,
      "'menu-bar.workspaces' must be one of \"focused\", \"visible\", \"all-by-monitor\", \"all-by-name\""
    ),
    (
      "[menu-bar]\nworkspaces = [\"all\"]", 2, 14,
      "'menu-bar.workspaces' must be a string or a table of single-monitor and multi-monitor"
    ),
    (
      "[menu-bar]\nworkspaces = { dual-monitor = \"all\" }", 2, 16,
      "Unknown key 'menu-bar.workspaces.dual-monitor'"
    ),
    (
      "[menu-bar.workspaces]\nmulti-monitor = \"both\"", 2, 17,
      "'menu-bar.workspaces.multi-monitor' must be one of \"focused\", \"visible\", \"all-by-monitor\", \"all-by-name\""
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
    ("[[rule]]\nbundle-id = \"x\"", 1, 1, "A rule needs an 'action'"),
    (
      "[[rule]]\naction = \"fly\"", 2, 10,
      "Unknown action 'fly' in 'rule.action': expected float, tile, ignore or workspace <name>"
    ),
    ("rule = \"float\"", 1, 8, "'rule' must be written as [[rule]] tables"),
  ])
  func errorsPointAtTheProblem(_ text: String, _ line: Int, _ column: Int, _ message: String) {
    #expect(throws: ConfigDecodingError(line: line, column: column, message: message)) {
      try Config(toml: text)
    }
  }

  @Test func invalidTitlePatternsAreRejected() {
    let error = #expect(throws: ConfigDecodingError.self) {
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
    #expect(ConfigDecodingError(line: 2, column: 9, message: "Oops").description == "2:9: Oops")
    #expect(
      ConfigDecodingError(line: 1, column: 1, message: "Oops", preset: "dwm").description
        == "1:1: Oops in preset 'dwm'")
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
