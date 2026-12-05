import Testing

@testable import HitagiCore

private let area = Rect(x: 0, y: 0, width: 1000, height: 600)

private func context(_ laidOut: [UInt32], recent: [UInt32] = []) -> LayoutContext {
  LayoutContext(
    innerGap: 10, tiled: Set(laidOut.map(window)),
    recency: Dictionary(uniqueKeysWithValues: recent.enumerated().map { (window($1), $0) }),
    settings: Config.default.layout)
}

private func strip(_ columns: [[UInt32]], width: Double = 0.5) -> StripLayout {
  StripLayout(columns: columns.map { Column($0.map(window), width: width) })
}

private func xs(_ strip: StripLayout, _ context: LayoutContext) -> [Double?] {
  let frames = strip.frames(in: area, context: context)
  return strip.windows.map { frames[$0]?.minX }
}

struct StripTests {
  @Test func columnsTakeTheirShareOfTheViewWithGapsBetween() {
    let all = context([1, 2, 3])
    let frames = strip([[1], [2], [3]]).frames(in: area, context: all)
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 495, height: 600))
    #expect(frames[window(2)] == Rect(x: 505, y: 0, width: 495, height: 600))
    #expect(frames[window(3)] == Rect(x: 1010, y: 0, width: 495, height: 600))
    let thirds = StripLayout(
      columns: [Column([window(1)], width: 1 / 3.0), Column([window(2)], width: 2 / 3.0)])
    #expect(thirds.frames(in: area, context: all)[window(2)]?.maxX == 1000)
  }

  @Test func windowsOfAColumnShareItsHeight() {
    let frames = strip([[1, 2, 3]]).frames(in: area, context: context([1, 3]))
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 495, height: 295))
    #expect(frames[window(3)] == Rect(x: 0, y: 305, width: 495, height: 295))
    #expect(frames[window(2)] == nil)
  }

  @Test func columnsWithoutLaidOutWindowsTakeNoSpace() {
    #expect(xs(strip([[1], [2], [3]]), context([1, 3])) == [0, nil, 505])
  }

  @Test func aNewColumnGoesRightOfTheActiveOne() {
    var layout = strip([[1], [2], [3]])
    layout.insert(
      window(4), beside: nil, before: false, width: 0.5, context: context([1, 2, 3], recent: [2]))
    #expect(layout.windows == [1, 2, 4, 3].map(window))
    layout.insert(window(5), beside: window(1), before: true, width: 0.5, context: context([]))
    #expect(layout.windows == [5, 1, 2, 4, 3].map(window))
    var empty = StripLayout()
    empty.insert(window(1), beside: nil, before: false, width: 0.5, context: context([]))
    #expect(empty.windows == [window(1)])
  }

  @Test func theViewScrollsOnlyAsFarAsTheActiveColumnNeeds() {
    let all = context([1, 2, 3, 4])
    var layout = strip([[1], [2], [3], [4]])
    layout.reveal(window(3), along: area.width, context: all)
    #expect(xs(layout, all) == [-505, 0, 505, 1010])
    layout.reveal(window(2), along: area.width, context: all)
    #expect(xs(layout, all) == [-505, 0, 505, 1010])
    layout.reveal(window(1), along: area.width, context: all)
    #expect(xs(layout, all) == [0, 505, 1010, 1515])
  }

  @Test func theActiveColumnIsTheMostRecentLaidOutWindow() {
    var layout = strip([[1], [2], [3]])
    layout.revealActiveColumn(along: area.width, context: context([1, 2], recent: [3, 1]))
    #expect(layout.anchor == window(1))
    layout.revealActiveColumn(along: area.width, context: context([1, 2, 3], recent: [3, 1]))
    #expect(xs(layout, context([1, 2, 3])) == [-505, 0, 505])
  }

  @Test func aFullWidthColumnFillsTheView() {
    let all = context([1, 2])
    var layout = StripLayout(
      columns: [Column([window(1)], width: 0.5), Column([window(2)], width: 1)])
    layout.reveal(window(2), along: area.width, context: all)
    #expect(layout.frames(in: area, context: all)[window(2)] == area)
  }

  @Test func centeringPutsTheColumnInTheMiddle() {
    let all = context([1, 2])
    var layout = strip([[1], [2]])
    layout.center(window(1), along: area.width, context: all)
    #expect(
      layout.frames(in: area, context: all)[window(1)]
        == Rect(x: 253, y: 0, width: 495, height: 600))
  }

  @Test func removingAnotherColumnKeepsTheActiveOneInPlace() {
    let all = context([1, 2, 3])
    var layout = strip([[1], [2], [3]])
    layout.reveal(window(3), along: area.width, context: all)
    layout.remove(window(2), along: area.width, context: all)
    #expect(xs(layout, all) == [0, 505])
  }

  @Test func removingTheActiveColumnLetsItsRightNeighbourTakeItsPlace() {
    let all = context([1, 2, 3])
    var layout = strip([[1], [2], [3]])
    layout.reveal(window(2), along: area.width, context: all)
    layout.remove(window(2), along: area.width, context: all)
    #expect(layout.anchor == window(3))
    #expect(xs(layout, all) == [0, 505])
    layout.remove(window(3), along: area.width, context: all)
    #expect(layout.anchor == window(1))
    #expect(xs(layout, all) == [0])
    layout.remove(window(1), along: area.width, context: all)
    #expect(layout == StripLayout())
  }

  @Test func removingAWindowKeepsItsColumnWhileOthersRemain() {
    let all = context([1, 2, 3])
    var layout = strip([[1], [2, 3]])
    layout.reveal(window(2), along: area.width, context: all)
    layout.remove(window(2), along: area.width, context: all)
    #expect(layout.columns.map(\.windows) == [[window(1)], [window(3)]])
    #expect(layout.anchor == window(3))
    #expect(xs(layout, all) == [0, 505])
  }
}
