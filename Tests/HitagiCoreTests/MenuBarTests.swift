import Testing

@testable import HitagiCore

struct MenuBarTests {
  private typealias Entry = (WorkspaceName, WorkspaceIndicator.Emphasis)

  private static func config(_ style: MenuBarStyle) -> Config {
    gaplessConfig.with {
      $0.menuBar = style
      $0.workspaces = ["1", "9"].map { WorkspaceSettings(name: $0, isPersistent: true) }
    }
  }

  private static func spread(
    _ style: MenuBarStyle, monitors: [Monitor], endingOn side: String = "left"
  ) throws -> [WorkspaceGroup] {
    var state = CoreState.make(config: config(style), monitors: monitors, windows: [1])
    try state.run("workspace 3")
    state.open(2)
    if monitors.count > 1 {
      try state.run("focus-monitor right")
      state.open(3)
      try state.run("workspace 5")
      state.open(4)
      try state.run("focus-monitor \(side)")
    }
    return state.presentation.status.groups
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

  @Test func eachStyleListsTheWorkspacesOfTwoMonitorsItsOwnWay() throws {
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
      try Self.spread(.monitors, monitors: monitors)
        == Self.groups(
          focused: "3", visible: visible,
          [
            ("Built-in", [("1", .dimmed), ("3", .filled)]),
            ("External", [("2", .dimmed), ("5", .plain)]),
          ]))
    #expect(
      try Self.spread(.workspaces, monitors: monitors)
        == Self.groups(
          focused: "3", visible: visible,
          [(nil, [("1", .dimmed), ("2", .dimmed), ("3", .filled), ("5", .outlined)])]))
    #expect(try Self.spread(.icon, monitors: monitors).isEmpty)
  }

  @Test func theFilledWorkspaceFollowsFocusToTheOtherMonitor() throws {
    #expect(
      try Self.spread(.monitors, monitors: [mainMonitor, rightMonitor], endingOn: "right")
        == Self.groups(
          focused: "5", visible: ["3", "5"],
          [
            ("Built-in", [("1", .dimmed), ("3", .plain)]),
            ("External", [("2", .dimmed), ("5", .filled)]),
          ]))
  }

  @Test(arguments: [MenuBarStyle.focused, .visible, .monitors])
  func oneMonitorShowsOnlyTheFocusedWorkspace(_ style: MenuBarStyle) throws {
    #expect(
      try Self.spread(style, monitors: [mainMonitor])
        == Self.groups(focused: "3", visible: ["3"], [(nil, [("3", .plain)])]))
  }

  @Test func oneMonitorStillListsEveryWorkspaceWithWindowsByName() throws {
    #expect(
      try Self.spread(.workspaces, monitors: [mainMonitor])
        == Self.groups(focused: "3", visible: ["3"], [(nil, [("1", .dimmed), ("3", .filled)])]))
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
    let state = CoreState(config: Self.config(.monitors))
    #expect(
      state.presentation.status.groups
        == Self.groups(focused: "1", visible: [], [(nil, [("1", .plain)])]))
  }

  private static func scrolling(_ style: MenuBarStyle) throws -> Status {
    let config = gaplessConfig.with {
      $0.layout.defaultKind = .scroll
      $0.menuBar = style
    }
    var state = CoreState.make(
      config: config, monitors: [mainMonitor, rightMonitor], windows: [1, 2, 3])
    try state.run("focus-monitor right")
    state.open(4)
    try state.run("focus-monitor left")
    return state.presentation.status
  }

  @Test func everyMonitorShowsItsColumnsButOnlyTheFocusedOneMarksAColumn() throws {
    let status = try Self.scrolling(.monitors)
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

  @Test(arguments: [MenuBarStyle.focused, .visible, .workspaces])
  func otherStylesShowOnlyTheFocusedColumnsAfterTheNames(_ style: MenuBarStyle) throws {
    let status = try Self.scrolling(style)
    #expect(status.groups.allSatisfy { $0.workspaces.allSatisfy { $0.scroll == nil } })
    #expect(status.scroll == ScrollStatus(columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2))
  }
}
