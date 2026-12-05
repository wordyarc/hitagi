import Testing

@testable import HitagiCore

struct LayoutTests {
  func context(
    _ windows: [UInt32], gap: Double = 0, padding: Double = 0, tabHeight: Double = 0,
    recent: [UInt32] = []
  ) -> LayoutContext {
    LayoutContext(
      innerGap: gap,
      accordionPadding: padding,
      tabHeight: tabHeight,
      tiled: Set(windows.map(window)),
      recency: Dictionary(uniqueKeysWithValues: recent.enumerated().map { (window($1), $0) })
    )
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

  @Test func accordionStacksAroundTheRecentChild() {
    let root = Container(
      orientation: .horizontal, layout: .accordion,
      children: (1...3).map { Child(.window(window($0))) })
    let frames = root.frames(
      in: Rect(x: 0, y: 0, width: 200, height: 50),
      context: context([1, 2, 3], padding: 20, recent: [2, 1, 3])
    )
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 160, height: 50))
    #expect(frames[window(2)] == Rect(x: 20, y: 0, width: 160, height: 50))
    #expect(frames[window(3)] == Rect(x: 40, y: 0, width: 160, height: 50))
  }

  @Test func accordionReservesTabsAboveItsWindows() {
    let root = Container(
      orientation: .horizontal, layout: .accordion,
      children: (1...3).map { Child(.window(window($0))) })
    let arrangement = root.arrangement(
      in: Rect(x: 0, y: 0, width: 200, height: 100),
      context: context([1, 2, 3], gap: 5, tabHeight: 20, recent: [2, 1, 3])
    )
    #expect(
      arrangement.stacks == [
        Stack(
          frame: Rect(x: 0, y: 0, width: 200, height: 20), orientation: .horizontal,
          windows: [1, 2, 3].map(window), active: 1)
      ])
    #expect(arrangement.frames[window(2)] == Rect(x: 0, y: 25, width: 200, height: 75))
  }

  @Test func verticalAccordionListsItsTabsInRows() {
    let root = Container(
      orientation: .vertical, layout: .accordion,
      children: (1...3).map { Child(.window(window($0))) })
    let arrangement = root.arrangement(
      in: Rect(x: 0, y: 0, width: 200, height: 200),
      context: context([1, 2, 3], gap: 5, tabHeight: 20, recent: [2, 1, 3])
    )
    #expect(
      arrangement.stacks == [
        Stack(
          frame: Rect(x: 0, y: 0, width: 200, height: 60), orientation: .vertical,
          windows: [1, 2, 3].map(window), active: 1)
      ])
    #expect(arrangement.frames[window(2)] == Rect(x: 0, y: 65, width: 200, height: 135))
  }

  @Test func singleWindowAccordionHasNoTabs() {
    let root = Container(
      orientation: .vertical, layout: .accordion,
      children: [Child(.window(window(1))), Child(.window(window(2)))])
    let arrangement = root.arrangement(
      in: Rect(x: 0, y: 0, width: 200, height: 100), context: context([2], tabHeight: 20))
    #expect(arrangement.stacks.isEmpty)
    #expect(arrangement.frames[window(2)] == Rect(x: 0, y: 0, width: 200, height: 100))
  }

  @Test func nestedStacksNameTheirRecentWindow() {
    let inner = Container(
      orientation: .vertical, children: [Child(.window(window(2))), Child(.window(window(3)))])
    let root = Container(
      orientation: .horizontal, layout: .accordion,
      children: [Child(.window(window(1))), Child(.container(inner))])
    let arrangement = root.arrangement(
      in: Rect(x: 0, y: 0, width: 200, height: 100),
      context: context([1, 2, 3], tabHeight: 20, recent: [3, 1, 2]))
    #expect(arrangement.stacks.map(\.windows) == [[window(1), window(3)]])
    #expect(arrangement.stacks.map(\.active) == [1])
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
}
