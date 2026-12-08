import Testing

@testable import HitagiCore

struct MenuBarTests {
  private typealias Entry = (WorkspaceName, WorkspaceIndicator.Emphasis)

  private static func naming(_ workspaces: MenuBarWorkspaces) -> MenuBarSettings {
    MenuBarSettings(
      style: .names, singleMonitorWorkspaces: workspaces, multiMonitorWorkspaces: workspaces)
  }

  private static func config(_ menuBar: MenuBarSettings) -> Config {
    gaplessConfig.with {
      $0.menuBar = menuBar
      $0.workspaces = ["1", "9"].map { WorkspaceSettings(name: $0, isPersistent: true) }
    }
  }

  private static func spread(
    _ workspaces: MenuBarWorkspaces, monitors: [Monitor], endingOn side: String = "left"
  ) throws -> [WorkspaceGroup] {
    try spread(naming(workspaces), monitors: monitors, endingOn: side).presentation.status.groups
  }

  private static func spread(
    _ menuBar: MenuBarSettings, monitors: [Monitor], endingOn side: String = "left"
  ) throws -> CoreState {
    var state = CoreState.make(config: config(menuBar), monitors: monitors, windows: [1])
    try state.run("workspace 3")
    state.open(2)
    if monitors.count > 1 {
      try state.run("focus-monitor right")
      state.open(3)
      try state.run("workspace 5")
      state.open(4)
      try state.run("focus-monitor \(side)")
    }
    return state
  }

  private static func groups(
    focused: WorkspaceName, visible: Set<WorkspaceName>, _ groups: [(String?, [Entry])]
  ) -> [WorkspaceGroup] {
    groups.map { monitorName, entries in
      WorkspaceGroup(
        monitorName: monitorName,
        workspaces: entries.map { name, emphasis in
          WorkspaceIndicator(
            name: name, isVisible: visible.contains(name), isFocused: name == focused,
            emphasis: emphasis)
        })
    }
  }

  @Test func eachChoiceNamesTheWorkspacesOfTwoMonitorsItsOwnWay() throws {
    let monitors = [mainMonitor, rightMonitor]
    let visible: Set<WorkspaceName> = ["3", "5"]
    #expect(
      try Self.spread(.focused, monitors: monitors)
        == Self.groups(focused: "3", visible: visible, [(nil, [("3", .plain)])]))
    #expect(
      try Self.spread(.visible, monitors: monitors)
        == Self.groups(
          focused: "3", visible: visible,
          [("Built-in", [("3", .plain)]), ("External", [("5", .dimmed)])]))
    #expect(
      try Self.spread(.allByMonitor, monitors: monitors)
        == Self.groups(
          focused: "3", visible: visible,
          [
            ("Built-in", [("1", .dimmed), ("3", .filled), ("9", .dimmed)]),
            ("External", [("2", .dimmed), ("5", .plain)]),
          ]))
    #expect(
      try Self.spread(.allByName, monitors: monitors)
        == Self.groups(
          focused: "3", visible: visible,
          [
            (
              nil,
              [("1", .dimmed), ("2", .dimmed), ("3", .filled), ("5", .outlined), ("9", .dimmed)]
            )
          ]))
  }

  @Test(arguments: MenuBarWorkspaces.allCases)
  func theIconNamesNoWorkspace(_ workspaces: MenuBarWorkspaces) throws {
    var menuBar = Self.naming(workspaces)
    menuBar.style = .icon
    for monitors in [[mainMonitor], [mainMonitor, rightMonitor]] {
      let status = try Self.spread(menuBar, monitors: monitors).presentation.status
      #expect(status.groups.isEmpty)
      #expect(status.scroll == nil)
      #expect(status.menuBarStyle == .icon)
    }
  }

  @Test func theFilledWorkspaceFollowsFocusToTheOtherMonitor() throws {
    #expect(
      try Self.spread(.allByMonitor, monitors: [mainMonitor, rightMonitor], endingOn: "right")
        == Self.groups(
          focused: "5", visible: ["3", "5"],
          [
            ("Built-in", [("1", .dimmed), ("3", .plain), ("9", .dimmed)]),
            ("External", [("2", .dimmed), ("5", .filled)]),
          ]))
  }

  @Test(arguments: [naming(.focused), naming(.visible), gaplessConfig.menuBar])
  func oneMonitorShowsOnlyTheFocusedWorkspace(_ menuBar: MenuBarSettings) throws {
    #expect(
      try Self.spread(menuBar, monitors: [mainMonitor]).presentation.status.groups
        == Self.groups(focused: "3", visible: ["3"], [(nil, [("3", .plain)])]))
  }

  @Test(arguments: [MenuBarWorkspaces.allByMonitor, .allByName])
  func oneMonitorListsEveryWorkspaceInOneUnnamedGroup(
    _ workspaces: MenuBarWorkspaces
  ) throws {
    #expect(
      try Self.spread(workspaces, monitors: [mainMonitor])
        == Self.groups(
          focused: "3", visible: ["3"], [(nil, [("1", .dimmed), ("3", .filled), ("9", .dimmed)])]))
  }

  @Test func byDefaultASecondMonitorListsEveryWorkspace() throws {
    #expect(
      try Self.spread(gaplessConfig.menuBar, monitors: [mainMonitor, rightMonitor])
        .presentation.status.groups
        == Self.spread(.allByMonitor, monitors: [mainMonitor, rightMonitor]))
  }

  @Test func unpluggingAMonitorSwitchesToTheSingleMonitorChoice() throws {
    let menuBar = MenuBarSettings(
      style: .names, singleMonitorWorkspaces: .allByName, multiMonitorWorkspaces: .visible)
    var state = try Self.spread(menuBar, monitors: [mainMonitor, rightMonitor])
    #expect(
      state.presentation.status.groups
        == Self.groups(
          focused: "3", visible: ["3", "5"],
          [("Built-in", [("3", .plain)]), ("External", [("5", .dimmed)])]))
    state.send(.monitorsChanged([mainMonitor]))
    #expect(
      state.presentation.status.groups
        == Self.groups(
          focused: "3", visible: ["3"],
          [(nil, [("1", .dimmed), ("2", .dimmed), ("3", .filled), ("5", .dimmed), ("9", .dimmed)])])
    )
  }

  @Test func groupsFollowTheMonitorOrderAndKeepAnEmptyWorkspaceOnScreen() {
    let state = CoreState.make(
      config: gaplessConfig, monitors: [rightMonitor, mainMonitor], windows: [1])
    #expect(
      state.presentation.status.groups
        == Self.groups(
          focused: "1", visible: ["1", "2"],
          [("Built-in", [("1", .filled)]), ("External", [("2", .plain)])]))
  }

  @Test func theFocusedWorkspaceIsShownBeforeTheFirstEvent() {
    let state = CoreState(config: Self.config(Self.naming(.allByMonitor)))
    #expect(
      state.presentation.status.groups
        == Self.groups(focused: "1", visible: [], [(nil, [("1", .plain)])]))
  }

  private static func scrolling(
    _ workspaces: MenuBarWorkspaces, monitors: [Monitor] = [mainMonitor, rightMonitor]
  ) throws -> Status {
    let config = gaplessConfig.with {
      $0.layout.defaultKind = .scroll
      $0.menuBar = naming(workspaces)
    }
    var state = CoreState.make(config: config, monitors: monitors, windows: [1, 2, 3])
    if monitors.count > 1 {
      try state.run("focus-monitor right")
      state.open(4)
      try state.run("focus-monitor left")
    }
    return state.presentation.status
  }

  @Test func everyMonitorShowsItsColumnsButOnlyTheFocusedOneMarksAColumn() throws {
    let status = try Self.scrolling(.allByMonitor)
    var expected = Self.groups(
      focused: "1", visible: ["1", "2"],
      [("Built-in", [("1", .filled)]), ("External", [("2", .plain)])])
    expected[0].workspaces[0].scroll = ScrollStatus(
      columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2)
    expected[1].workspaces[0].scroll = ScrollStatus(
      columnCount: 1, visibleColumns: 0..<1, focusedColumn: nil)
    #expect(status.groups == expected)
    #expect(status.scroll == nil)
  }

  @Test func oneMonitorPutsTheColumnsRightAfterTheFocusedName() throws {
    var expected = Self.groups(focused: "1", visible: ["1"], [(nil, [("1", .filled)])])
    expected[0].workspaces[0].scroll = ScrollStatus(
      columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2)
    let status = try Self.scrolling(.allByMonitor, monitors: [mainMonitor])
    #expect(status.groups == expected)
    #expect(status.scroll == nil)
  }

  @Test(arguments: [MenuBarWorkspaces.focused, .visible, .allByName])
  func otherChoicesShowOnlyTheFocusedColumnsAfterTheNames(_ workspaces: MenuBarWorkspaces) throws {
    let status = try Self.scrolling(workspaces)
    #expect(status.groups.allSatisfy { $0.workspaces.allSatisfy { $0.scroll == nil } })
    #expect(status.scroll == ScrollStatus(columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2))
  }
}
