import Testing

@testable import HitagiCore

struct LayoutTests {
  func context(_ windows: [UInt32], gap: Double = 0, padding: Double = 0, recent: [UInt32] = [])
    -> LayoutContext
  {
    LayoutContext(
      innerGap: gap,
      accordionPadding: padding,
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
