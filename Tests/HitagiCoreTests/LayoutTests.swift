import Testing

@testable import HitagiCore

struct LayoutTests {
  func context(_ windows: [UInt32], gap: Double = 0) -> LayoutContext {
    LayoutContext(
      innerGap: gap, tiled: Set(windows.map(window)), recency: [:], settings: gaplessConfig.layout)
  }

  @Test func tilesSplitByWeightWithGaps() {
    let root = Container(
      orientation: .horizontal,
      children: [Child(.window(window(1)), weight: 1), Child(.window(window(2)), weight: 3)]
    )
    let frames = root.frames(
      in: Rect(x: 0, y: 0, width: 410, height: 100), context: context([1, 2], gap: 10))
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 100, height: 100))
    #expect(frames[window(2)] == Rect(x: 110, y: 0, width: 300, height: 100))
  }

  @Test func roundingLeavesNoSlivers() {
    let root = Container(
      orientation: .vertical, children: (1...3).map { Child(.window(window($0))) })
    let frames = root.frames(
      in: Rect(x: 0, y: 0, width: 100, height: 100), context: context([1, 2, 3]))
    let rects = (1...3).compactMap { frames[window($0)] }
    #expect(rects.allSatisfy { $0.height == $0.height.rounded() && $0.minY == $0.minY.rounded() })
    #expect(
      rects[0].maxY == rects[1].minY && rects[1].maxY == rects[2].minY && rects[2].maxY == 100)
  }

  @Test func excludedWindowsGiveUpTheirSpace() {
    let root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.window(window(2)))])
    let frames = root.frames(in: Rect(x: 0, y: 0, width: 100, height: 50), context: context([2]))
    #expect(frames == [window(2): Rect(x: 0, y: 0, width: 100, height: 50)])
  }

  @Test func hiddenCornerAvoidsNeighbouringMonitor() {
    let size = Rect(x: 0, y: 0, width: 300, height: 200)
    #expect(size.hiddenOrigin(on: mainMonitor, among: [mainMonitor]) == Point(x: 999, y: 599))
    #expect(
      size.hiddenOrigin(on: mainMonitor, among: [mainMonitor, rightMonitor])
        == Point(x: -299, y: 599))
    #expect(
      size.hiddenOrigin(on: rightMonitor, among: [mainMonitor, rightMonitor])
        == Point(x: 1799, y: 599))
  }

  @Test func windowsHideOffAnExternalDisplayAboveTheLaptop() {
    let laptop = Monitor(
      id: MonitorID(rawValue: "laptop"), name: "Built-in",
      frame: Rect(x: 0, y: 0, width: 1512, height: 982),
      visibleFrame: Rect(x: 0, y: 32, width: 1512, height: 950), isMain: true)
    let above = Monitor(
      id: MonitorID(rawValue: "above"), name: "External",
      frame: Rect(x: -192, y: -1080, width: 1920, height: 1080),
      visibleFrame: Rect(x: -192, y: -1080, width: 1920, height: 1055), isMain: false)
    let size = Rect(x: 0, y: 0, width: 1200, height: 800)
    for monitor in [laptop, above] {
      let hidden = Rect(
        origin: size.hiddenOrigin(on: monitor, among: [laptop, above]), size: size.size)
      #expect(hidden.intersects(monitor.frame))
      #expect(![laptop, above].contains { $0.id != monitor.id && $0.frame.intersects(hidden) })
    }
  }

  @Test func windowsHideOnAnotherMonitorWhenBothCornersAreTaken() {
    let size = Rect(x: 0, y: 0, width: 300, height: 200)
    let below = Monitor(
      id: MonitorID(rawValue: "below"), name: "Below",
      frame: Rect(x: 0, y: 600, width: 1000, height: 600),
      visibleFrame: Rect(x: 0, y: 600, width: 1000, height: 600), isMain: false)
    #expect(
      size.hiddenOrigin(on: mainMonitor, among: [mainMonitor, below]) == Point(x: 999, y: 1199))
    #expect(
      size.hiddenOrigin(on: mainMonitor, among: [leftMonitor, mainMonitor, rightMonitor])
        == Point(x: -1299, y: 599))
  }

  @Test(arguments: [
    [Rect(x: 0, y: 0, width: 1920, height: 1080)],
    [
      Rect(x: -2560, y: -180, width: 2560, height: 1440),
      Rect(x: 0, y: 0, width: 1920, height: 1080),
      Rect(x: 1920, y: -180, width: 2560, height: 1440),
    ],
    [
      Rect(x: 0, y: 0, width: 1920, height: 1080), Rect(x: 0, y: 1080, width: 1920, height: 1080),
      Rect(x: 1920, y: 540, width: 1080, height: 1920),
    ],
    [
      Rect(x: 0, y: 0, width: 1512, height: 982), Rect(x: -524, y: 982, width: 2560, height: 1440),
    ],
  ])
  func onlyTheCornerOfAHiddenWindowShows(_ frames: [Rect]) {
    let monitors = frames.enumerated().map { index, frame in
      Monitor(
        id: MonitorID(rawValue: "\(index)"), name: "\(index)", frame: frame, visibleFrame: frame,
        isMain: index == 0)
    }
    for monitor in monitors {
      for size in [Size(width: 300, height: 200), Size(width: 1900, height: 1400)] {
        let window = Rect(origin: monitor.frame.origin, size: size)
        let hidden = Rect(
          origin: window.hiddenOrigin(on: monitor, among: monitors), size: size)
        #expect(monitors.reduce(0) { $0 + $1.frame.overlap(with: hidden) } == 1)
      }
    }
  }

  @Test func aWindowHiddenOnAnotherMonitorReturnsToItsOwn() throws {
    var state = CoreState.make(
      monitors: [leftMonitor, mainMonitor, rightMonitor], windows: [1])
    let shown = state.windows[window(1)]?.frame
    try state.run("workspace 9")
    #expect(
      state.ledger.placement(of: window(1)) == .hidden(Point(x: -1999, y: 599)))
    try state.run("workspace-back-and-forth")
    #expect(state.windows[window(1)]?.frame == shown)
    #expect(
      state.monitor(of: try #require(state.windows[window(1)]?.workspace))?.id == mainMonitor.id)
  }
}
