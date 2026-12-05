import Testing

@testable import HitagiCore

struct TileLimitTests {
  @Test func narrowTilesBecomeAnAccordionWithTheFocusedWindow() {
    let config = gaplessConfig.with { $0.minTileWidth = 400 }
    let state = CoreState.make(config: config, windows: [1, 2, 3, 4])
    #expect(state.tree() == "h[1 va[2 3 4]]")
    #expect(state.frame(of: 1) == Rect(x: 0, y: 0, width: 500, height: 600))
    #expect(state.frame(of: 4)?.width == 500)
  }

  @Test func lowTilesBecomeAnAccordionOnPortraitMonitors() {
    let portrait = Monitor(
      id: MonitorID(rawValue: "portrait"),
      name: "Portrait",
      frame: Rect(x: 0, y: 0, width: 600, height: 1000),
      visibleFrame: Rect(x: 0, y: 0, width: 600, height: 1000),
      isMain: true
    )
    let config = gaplessConfig.with {
      $0.defaultOrientation = .vertical
      $0.minTileHeight = 300
    }
    let state = CoreState.make(config: config, monitors: [portrait], windows: [1, 2, 3, 4])
    #expect(state.tree() == "v[1 2 ha[3 4]]")
  }

  @Test func zeroTurnsTheLimitOff() {
    let state = CoreState.make(windows: [1, 2, 3, 4])
    #expect(state.tree() == "h[1 2 3 4]")
  }

  @Test func manyWindowsAtLaunchKeepUsableTiles() {
    let monitor = Monitor(
      id: MonitorID(rawValue: "fhd"),
      name: "Full HD",
      frame: Rect(x: 0, y: 0, width: 1920, height: 1080),
      visibleFrame: Rect(x: 0, y: 25, width: 1920, height: 1055),
      isMain: true
    )
    var state = CoreState.make(config: .default, monitors: [monitor])
    state.send(.appSnapshot(pid, (1...8).map { info($0) }))
    let frames = state.frames(of: "1")
    #expect(frames.count == 8)
    #expect(frames.values.allSatisfy { $0.width >= Config.default.minTileWidth })
    #expect(state.tree() == "h[va[1 8 7 6 5] 4 3 2]")
  }
}
