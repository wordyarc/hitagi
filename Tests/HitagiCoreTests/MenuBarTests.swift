import Testing

@testable import HitagiCore

struct MenuBarTests {
  private static func config(_ style: MenuBarStyle) -> Config {
    gaplessConfig.with {
      $0.menuBar = style
      $0.workspaces = ["1", "9"].map { WorkspaceSettings(name: $0, isPersistent: true) }
    }
  }

  private static func spread(_ style: MenuBarStyle, monitors: [Monitor]) throws -> CoreState {
    var state = CoreState.make(config: config(style), monitors: monitors, windows: [1])
    try state.run("workspace 3")
    state.open(2)
    if monitors.count > 1 {
      try state.run("focus-monitor right")
      state.open(3)
      try state.run("workspace 5")
      state.open(4)
      try state.run("focus-monitor left")
    }
    return state
  }

  private static func group(
    _ monitor: String?, _ workspaces: [(WorkspaceName, WorkspaceIndicator.Emphasis)]
  ) -> WorkspaceGroup {
    WorkspaceGroup(
      monitor: monitor,
      workspaces: workspaces.map { WorkspaceIndicator(name: $0, emphasis: $1) })
  }

  @Test func eachStyleListsTheWorkspacesOfTwoMonitorsItsOwnWay() throws {
    let monitors = [mainMonitor, rightMonitor]
    #expect(
      try Self.spread(.focused, monitors: monitors).status.groups
        == [Self.group(nil, [("3", .plain)])])
    #expect(
      try Self.spread(.visible, monitors: monitors).status.groups
        == [Self.group("Built-in", [("3", .plain)]), Self.group("External", [("5", .dimmed)])])
    #expect(
      try Self.spread(.monitors, monitors: monitors).status.groups == [
        Self.group("Built-in", [("1", .dimmed), ("3", .filled)]),
        Self.group("External", [("2", .dimmed), ("5", .plain)]),
      ])
    #expect(
      try Self.spread(.workspaces, monitors: monitors).status.groups == [
        Self.group(nil, [("1", .dimmed), ("2", .dimmed), ("3", .filled), ("5", .outlined)])
      ])
    #expect(try Self.spread(.icon, monitors: monitors).status.groups.isEmpty)
  }

  @Test func theFilledWorkspaceFollowsFocusToTheOtherMonitor() throws {
    var state = try Self.spread(.monitors, monitors: [mainMonitor, rightMonitor])
    try state.run("focus-monitor right")
    #expect(
      state.status.groups == [
        Self.group("Built-in", [("1", .dimmed), ("3", .plain)]),
        Self.group("External", [("2", .dimmed), ("5", .filled)]),
      ])
  }

  @Test(arguments: [MenuBarStyle.focused, .visible, .monitors])
  func oneMonitorShowsOnlyTheFocusedWorkspace(_ style: MenuBarStyle) throws {
    #expect(
      try Self.spread(style, monitors: [mainMonitor]).status.groups
        == [Self.group(nil, [("3", .plain)])])
  }

  @Test func oneMonitorStillListsEveryWorkspaceWithWindowsByName() throws {
    #expect(
      try Self.spread(.workspaces, monitors: [mainMonitor]).status.groups
        == [Self.group(nil, [("1", .dimmed), ("3", .filled)])])
  }

  @Test func groupsFollowTheMonitorOrderAndKeepAnEmptyWorkspaceOnScreen() {
    let state = CoreState.make(
      config: gaplessConfig, monitors: [rightMonitor, mainMonitor], windows: [1])
    #expect(
      state.status.groups == [
        Self.group("Built-in", [("1", .filled)]), Self.group("External", [("2", .plain)]),
      ])
  }

  private static func scrolling(_ style: MenuBarStyle) throws -> CoreState {
    let config = gaplessConfig.with {
      $0.layout.defaultKind = .scroll
      $0.menuBar = style
    }
    var state = CoreState.make(
      config: config, monitors: [mainMonitor, rightMonitor], windows: [1, 2, 3])
    try state.run("focus-monitor right")
    state.open(4)
    try state.run("focus-monitor left")
    return state
  }

  @Test func everyMonitorShowsItsColumnsButOnlyTheFocusedOneMarksAColumn() throws {
    let status = try Self.scrolling(.monitors).status
    #expect(
      status.groups == [
        WorkspaceGroup(
          monitor: "Built-in",
          workspaces: [
            WorkspaceIndicator(
              name: "1", emphasis: .filled,
              scroll: ScrollStatus(columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2))
          ]),
        WorkspaceGroup(
          monitor: "External",
          workspaces: [
            WorkspaceIndicator(
              name: "2", emphasis: .plain,
              scroll: ScrollStatus(columnCount: 1, visibleColumns: 0..<1, focusedColumn: nil))
          ]),
      ])
    #expect(status.scroll == nil)
  }

  @Test(arguments: [MenuBarStyle.focused, .visible, .workspaces])
  func otherStylesShowOnlyTheFocusedColumnsAfterTheNames(_ style: MenuBarStyle) throws {
    let status = try Self.scrolling(style).status
    #expect(status.groups.allSatisfy { $0.workspaces.allSatisfy { $0.scroll == nil } })
    #expect(status.scroll == ScrollStatus(columnCount: 3, visibleColumns: 1..<3, focusedColumn: 2))
  }
}
