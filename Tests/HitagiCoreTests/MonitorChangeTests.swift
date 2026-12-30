import Testing

@testable import HitagiCore

struct MonitorChangeTests {
  func stateOnTwoMonitors() throws -> CoreState {
    var state = CoreState.make(monitors: [mainMonitor, rightMonitor], windows: [1])
    try state.run("focus-monitor right")
    state.open(2)
    #expect(state.monitor(of: state.focusedWorkspace) == rightMonitor)
    return state
  }

  @Test func windowsStayWhereTheyAreUntilTheNewMonitorsAreKnown() throws {
    var state = try stateOnTwoMonitors()
    state.send(.sessionChanged(isActive: false))
    state.send(.monitorsChanging)
    let resumed = state.send(.sessionChanged(isActive: true))
    #expect(placements(in: resumed).isEmpty)
    #expect(resumed.contains(.app(pid, .snapshot)))
    #expect(placements(in: try state.run("workspace 1")).isEmpty)
    #expect(placements(in: try state.run("workspace 5")).isEmpty)

    let settled = placements(in: state.send(.monitorsChanged([mainMonitor])))
    #expect(state.focusedWorkspace == "5")
    #expect(Set(settled.keys) == [window(1), window(2)])
    for case .frame(let frame) in settled.values {
      #expect(frame.intersects(mainMonitor.frame))
    }
  }

  @Test func theFocusFollowsCommandsWhileMonitorsChange() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    state.send(.monitorsChanging)
    let effects = try state.run("workspace 2")
    #expect(effects == [.app(otherPID, .focus(window(2), state.revision))])
    #expect(
      placements(in: state.send(.monitorsChanged([mainMonitor])))[window(2)]
        == .frame(mainMonitor.frame))
  }

  @Test func overlaysWaitForTheNewMonitors() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("container-layout tabbed")
    #expect(!state.presentation.tabBars.isEmpty)
    let status = state.presentation.status
    state.send(.monitorsChanging)
    #expect(state.presentation.tabBars.isEmpty)
    #expect(state.presentation.status == status)
    state.send(.monitorsChanged([mainMonitor]))
    #expect(!state.presentation.tabBars.isEmpty)
  }

  @Test func quittingWhileMonitorsChangeStillRevealsHiddenWindows() throws {
    var state = try CoreState.withOtherAppOnWorkspace2()
    state.send(.monitorsChanging)
    #expect(placements(in: state.send(.terminationRequested))[window(2)] != nil)
  }
}
