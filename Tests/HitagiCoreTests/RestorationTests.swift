import Foundation
import Testing

@testable import HitagiCore

struct RestorationTests {
  func arrangedState() throws -> CoreState {
    var state = CoreState.make(windows: [1, 2, 3, 4, 5, 6])
    try state.run("move-to-workspace 2")
    try state.run("move-to-workspace 2")
    try state.run("join-with left")
    try state.run("focus left")
    try state.run("float on")
    try state.run("workspace 2")
    #expect(state.tree("1") == "h[1 v[3 4]]")
    #expect(state.workspaces["1"]?.floating == [window(2)])
    #expect(state.tree("2") == "h[6 5]")
    return state
  }

  func snapshot(_ raws: [UInt32]) -> Event {
    .appSnapshot(pid, raws.map { info($0, frame: Rect(x: 999, y: 599, width: 300, height: 200)) })
  }

  @Test func restartRestoresWorkspacesAndTrees() throws {
    let before = try arrangedState()
    let layout = try #require(before.savedSession)
    var after = CoreState.make()
    after.send(.sessionRestored(layout))
    #expect(after.savedSession == nil)
    after.send(snapshot([1, 2, 3, 4, 5, 6]))
    #expect(after.restoration == nil)
    #expect(after.savedSession == layout)
    #expect(after.focusedWorkspace == "2")
    #expect(after.tree("1") == before.tree("1"))
    #expect(after.tree("2") == before.tree("2"))
    #expect(after.workspaces["1"]?.floating == [window(2)])
  }

  @Test func restoringBSPKeepsSplitRatiosAndCollapsesMissingBranches() throws {
    var before = CoreState.make(windows: [1, 2, 3, 4])
    try before.run("layout bsp; orientation vertical; resize height +50; resize width +100")
    let data = try JSONEncoder().encode(try #require(before.savedSession))
    let session = try JSONDecoder().decode(SavedSession.self, from: data)
    var after = CoreState.make()
    after.send(.sessionRestored(session))
    var partial = after
    after.send(snapshot([4, 2, 1, 3]))
    #expect(after.workspaces["1"]?.layout == before.workspaces["1"]?.layout)
    #expect(after.frames(of: "1") == before.frames(of: "1"))
    partial.send(snapshot([4, 1]))
    #expect(partial.workspaces["1"]?.layoutKind == .bsp)
    #expect(partial.tree() == "h[1 4]")
    #expect(partial.frame(of: 4)?.width == 600)
  }

  @Test func aRestoredWorkspaceGoesBackToItsReconnectedMonitor() throws {
    var before = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try before.run("focus-monitor right")
    try before.run("workspace 5")
    before.open(2)
    try before.run("focus-monitor left")
    before.send(.monitorsChanged([mainMonitor]))
    #expect(before.workspaces["5"]?.monitor == mainMonitor.id)
    var after = CoreState.make(monitors: [mainMonitor, rightMonitor])
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(snapshot([1, 2]))
    #expect(after.windows[window(2)]?.workspace == "5")
    #expect(after.workspaces["5"]?.monitor == rightMonitor.id)
  }

  @Test func windowsKnownBeforeTheRestoreMoveToTheirPlaces() throws {
    let before = try arrangedState()
    var after = CoreState.make()
    after.send(snapshot([1, 2, 3, 4, 5, 6]))
    #expect(after.workspaces["2"] == nil)
    after.send(.sessionRestored(try #require(before.savedSession)))
    #expect(after.savedSession == before.savedSession)
  }

  @Test func closedWindowsEndTheRestoration() throws {
    let before = try arrangedState()
    var after = CoreState.make()
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(snapshot([1, 3, 5]))
    #expect(after.restoration == nil)
    #expect(after.tree("1") == "h[1 3]")
    #expect(after.tree("2") == "h[5]")
    after.send(.windowCreated(info(2)))
    #expect(after.windows[window(2)]?.workspace == "2")
    #expect(after.windows[window(2)]?.kind == .tiling)
  }

  @Test(arguments: [
    Event.command(CommandRequest(commands: [.workspace(.name("7"))])),
    .hotkeyPressed(Hotkey(.option, .z)),
    .mouseButtonChanged(isPressed: true, location: Point(x: 500, y: 300)),
  ])
  func inputEndsTheRestoration(_ input: Event) throws {
    let before = try arrangedState()
    var after = CoreState.make()
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(input)
    after.send(snapshot([1, 2, 3, 4, 5, 6]))
    #expect(Set(after.windows.values.map(\.workspace)) == [after.focusedWorkspace])
  }

  @Test func quittingTheRestoredAppEndsTheRestoration() throws {
    let before = try arrangedState()
    var after = CoreState.make()
    after.send(.sessionRestored(try #require(before.savedSession)))
    #expect(after.savedSession == nil)
    after.send(.appTerminated(pid))
    #expect(after.savedSession != nil)
  }

  @Test func windowsOfOtherProcessesAreNotClaimed() throws {
    let before = try arrangedState()
    var after = CoreState.make()
    let stranger = ProcessID(rawValue: 300)
    after.send(.appLaunched(App(pid: stranger, bundleID: nil, name: "Stranger")))
    after.send(.sessionRestored(try #require(before.savedSession)))
    after.send(
      .appSnapshot(
        stranger,
        [
          WindowInfo(
            id: window(4), pid: stranger, title: "", subrole: "AXStandardWindow",
            frame: Rect(x: 10, y: 10, width: 300, height: 200))
        ]
      ))
    #expect(after.windows[window(4)]?.workspace == after.focusedWorkspace)
    #expect(after.workspaces[after.focusedWorkspace]?.engine.windows == [window(4)])
  }

  @Test func layoutsOfQuitAppsAreIgnored() throws {
    let before = try arrangedState()
    var after = CoreState(config: gaplessConfig)
    after.send(.configLoaded(gaplessConfig))
    after.send(.monitorsChanged([mainMonitor]))
    after.send(.sessionRestored(try #require(before.savedSession)))
    #expect(after.restoration == nil)
    #expect(after.focusedWorkspace == "1")
  }

  @Test func savedLayoutsSurviveJSON() throws {
    let layout = try #require(try arrangedState().savedSession)
    let data = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(SavedSession.self, from: data) == layout)
  }
}
