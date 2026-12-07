import Testing

@testable import HitagiCore

struct PresentationTests {
  @Test func changesNameWhatSubscribersSee() throws {
    let config = gaplessConfig.with { $0.modes.append(BindingMode(name: "resize", bindings: [])) }
    var state = CoreState.make(config: config, windows: [1, 2])
    let main = state.presentation
    try state.run("mode resize")
    #expect(state.presentation.changes(since: main) == [.modeChanged("resize")])
    let resizing = state.presentation
    try state.run("mode main; mode resize")
    #expect(state.presentation == resizing)
    try state.run("focus left")
    #expect(state.presentation.changes(since: resizing) == [.windowFocused(window(1))])
  }

  @Test func overlaysDisappearWhileWindowsAreNotManaged() throws {
    var state = CoreState.make(windows: [1, 2])
    try state.run("container-layout tabbed")
    #expect(state.presentation.tabBars.count == 1)
    state.send(.sessionChanged(isActive: false))
    #expect(state.presentation.tabBars.isEmpty)
    #expect(state.presentation.status.workspace == state.focusedWorkspace)
    state.send(.sessionChanged(isActive: true))
    #expect(state.presentation.tabBars.count == 1)
  }
}
