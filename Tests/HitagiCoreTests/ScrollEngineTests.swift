import Testing

@testable import HitagiCore

private let area = Rect(x: 0, y: 0, width: 1000, height: 600)

private func context(_ laidOut: [UInt32], recent: [UInt32] = []) -> LayoutContext {
  LayoutContext(
    area: area, innerGap: 10, tiled: Set(laidOut.map(window)),
    recency: Dictionary(uniqueKeysWithValues: recent.enumerated().map { (window($1), $0) }),
    settings: gaplessConfig.layout)
}

private func strip(_ columns: [[UInt32]], width: Double = 0.5) -> ScrollLayout {
  ScrollLayout(columns: columns.map { Column($0.map(window), width: width) })
}

private func xs(_ strip: ScrollLayout, _ context: LayoutContext) -> [Double?] {
  let frames = strip.frames(context)
  return strip.windows.map { frames[$0]?.minX }
}

private func ids(_ strip: ScrollLayout) -> [[UInt32]] {
  strip.columns.map { $0.windows.map(\.rawValue) }
}

struct ScrollEngineTests {
  @Test func columnsTakeTheirShareOfTheViewWithGapsBetween() {
    let all = context([1, 2, 3])
    let frames = strip([[1], [2], [3]]).frames(all)
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 495, height: 600))
    #expect(frames[window(2)] == Rect(x: 505, y: 0, width: 495, height: 600))
    #expect(frames[window(3)] == Rect(x: 1010, y: 0, width: 495, height: 600))
    let thirds = ScrollLayout(
      columns: [Column([window(1)], width: 1 / 3.0), Column([window(2)], width: 2 / 3.0)])
    #expect(thirds.frames(all)[window(2)]?.maxX == 1000)
  }

  @Test func windowsOfAColumnShareItsHeight() {
    let frames = strip([[1, 2, 3]]).frames(context([1, 3]))
    #expect(frames[window(1)] == Rect(x: 0, y: 0, width: 495, height: 295))
    #expect(frames[window(3)] == Rect(x: 0, y: 305, width: 495, height: 295))
    #expect(frames[window(2)] == nil)
  }

  @Test func columnsWithoutLaidOutWindowsTakeNoSpace() {
    #expect(xs(strip([[1], [2], [3]]), context([1, 3])) == [0, nil, 505])
  }

  @Test func aNewColumnGoesRightOfTheActiveOneAndComesIntoView() {
    var layout = strip([[1], [2], [3]])
    layout.insert(window(4), beside: nil, side: nil, context: context([1, 2, 3, 4], recent: [2]))
    #expect(ids(layout) == [[1], [2], [4], [3]])
    #expect(xs(layout, context([1, 2, 3, 4])) == [-505, 0, 505, 1010])
    layout.insert(window(5), beside: window(1), side: .before, context: context([]))
    #expect(ids(layout) == [[5], [1], [2], [4], [3]])
    var empty = ScrollLayout()
    empty.insert(window(1), beside: nil, side: nil, context: context([1]))
    #expect(ids(empty) == [[1]])
    #expect(xs(empty, context([1])) == [0])
  }

  @Test func theViewScrollsOnlyAsFarAsTheActiveColumnNeeds() {
    let all = [UInt32](1...4)
    var layout = strip([[1], [2], [3], [4]])
    layout.arrange(context(all, recent: [3]))
    #expect(xs(layout, context(all)) == [-505, 0, 505, 1010])
    layout.arrange(context(all, recent: [2]))
    #expect(xs(layout, context(all)) == [-505, 0, 505, 1010])
    layout.arrange(context(all, recent: [1]))
    #expect(xs(layout, context(all)) == [0, 505, 1010, 1515])
    layout.arrange(context(all, recent: [4]))
    #expect(xs(layout, context(all)) == [-1010, -505, 0, 505])
  }

  @Test func theActiveColumnIsTheMostRecentLaidOutWindow() {
    var layout = strip([[1], [2], [3]])
    layout.arrange(context([1, 2], recent: [3, 1]))
    #expect(layout.anchor == window(1))
    layout.arrange(context([1, 2, 3], recent: [3, 1]))
    #expect(xs(layout, context([1, 2, 3])) == [-505, 0, 505])
  }

  @Test func aColumnWiderThanTheViewAlignsToItsLeftEdge() {
    var layout = ScrollLayout(
      columns: [Column([window(1)], width: 0.5), Column([window(2)], width: 1)])
    layout.arrange(context([1, 2], recent: [2]))
    #expect(layout.frames(context([1, 2]))[window(2)] == area)
  }

  @Test func centeringHoldsUntilAnotherColumnNeedsTheView() throws {
    let all = context([1, 2, 3], recent: [1])
    var layout = strip([[1], [2], [3]])
    #expect(try layout.apply(.centerColumn, to: window(1), context: all) == .done)
    layout.arrange(all)
    #expect(layout.frames(all)[window(1)] == Rect(x: 253, y: 0, width: 495, height: 600))
    layout.arrange(context([1, 2, 3], recent: [2]))
    #expect(xs(layout, all) == [0, 505, 1010])
    layout.arrange(context([1, 2, 3], recent: [3]))
    #expect(xs(layout, all) == [-505, 0, 505])
  }

  @Test func removingAnotherColumnKeepsTheActiveOneInPlace() {
    let all = context([1, 2, 3], recent: [3])
    var layout = strip([[1], [2], [3]])
    layout.arrange(all)
    layout.remove(window(2), context: all)
    #expect(xs(layout, all) == [0, 505])
  }

  @Test func removingTheActiveColumnLetsItsRightNeighbourTakeItsPlace() {
    let all = context([1, 2, 3])
    var layout = strip([[1], [2], [3]])
    layout.arrange(context([1, 2, 3], recent: [2]))
    layout.remove(window(2), context: all)
    #expect(layout.anchor == window(3))
    #expect(xs(layout, all) == [0, 505])
    layout.remove(window(3), context: all)
    #expect(layout.anchor == window(1))
    #expect(xs(layout, all) == [0])
    layout.remove(window(1), context: all)
    #expect(layout == ScrollLayout())
  }

  @Test func removingAWindowKeepsItsColumnWhileOthersRemain() {
    let all = context([1, 2, 3])
    var layout = strip([[1], [2, 3]])
    layout.arrange(context([1, 2, 3], recent: [2]))
    layout.remove(window(2), context: all)
    #expect(ids(layout) == [[1], [3]])
    #expect(layout.anchor == window(3))
    #expect(xs(layout, all) == [0, 505])
  }

  @Test func focusGoesToTheRecentWindowOfTheNextLaidOutColumnOrAlongTheColumn() {
    let layout = strip([[1], [2, 3], [4], [5]])
    let all = context([1, 2, 3, 5], recent: [3, 2])
    #expect(layout.neighbor(of: window(1), .right, context: all) == window(3))
    #expect(layout.neighbor(of: window(3), .right, context: all) == window(5))
    #expect(layout.neighbor(of: window(1), .left, context: all) == nil)
    #expect(layout.neighbor(of: window(2), .down, context: all) == window(3))
    #expect(layout.neighbor(of: window(3), .down, context: all) == nil)
  }

  @Test func movingSidewaysCarriesTheWholeColumnPastHiddenOnes() throws {
    let all = context([1, 2, 3, 5], recent: [2])
    var layout = strip([[1], [2, 3], [4], [5]])
    layout.arrange(all)
    #expect(try layout.apply(.move(.right), to: window(2), context: all) == .done)
    #expect(ids(layout) == [[1], [4], [5], [2, 3]])
    #expect(try layout.apply(.move(.right), to: window(2), context: all) == .atEdge(.right))
    #expect(try layout.apply(.move(.left), to: window(3), context: all) == .done)
    #expect(ids(layout) == [[1], [4], [2, 3], [5]])
  }

  @Test func movingSidewaysKeepsTheViewSoTheColumnVisiblyMoves() throws {
    let all = context([1, 2, 3], recent: [2])
    var layout = strip([[1], [2], [3]])
    layout.arrange(all)
    #expect(xs(layout, all) == [0, 505, 1010])
    _ = try layout.apply(.move(.left), to: window(2), context: all)
    layout.arrange(all)
    #expect(xs(layout, all) == [0, 505, 1010])
    #expect(ids(layout) == [[2], [1], [3]])
  }

  @Test func movingUpAndDownReordersTheColumn() throws {
    let all = context([1, 2, 3])
    var layout = strip([[1, 2, 3]])
    #expect(try layout.apply(.move(.up), to: window(3), context: context([1, 3])) == .done)
    #expect(ids(layout) == [[3, 2, 1]])
    #expect(try layout.apply(.move(.up), to: window(3), context: all) == .atEdge(.up))
  }

  @Test func consumeOrExpelJoinsALoneWindowToTheNeighbourAndExpelsOtherwise() throws {
    let all = context([1, 2, 3], recent: [2])
    var layout = strip([[1], [2], [3]])
    #expect(try layout.apply(.consumeOrExpel(.left), to: window(2), context: all) == .done)
    #expect(ids(layout) == [[1, 2], [3]])
    #expect(try layout.apply(.consumeOrExpel(.right), to: window(2), context: all) == .done)
    #expect(ids(layout) == [[1], [2], [3]])
    #expect(try layout.apply(.consumeOrExpel(.right), to: window(3), context: all) == .done)
    #expect(ids(layout) == [[1], [2], [3]])
    #expect(try layout.apply(.consumeOrExpel(.left), to: window(3), context: all) == .done)
    #expect(try layout.apply(.consumeOrExpel(.left), to: window(2), context: all) == .done)
    #expect(ids(layout) == [[1], [2], [3]])
  }

  @Test func aWindowWithOnlyHiddenColumnmatesIsAlone() throws {
    var layout = strip([[1], [2, 3]])
    let visible = context([1, 2])
    #expect(try layout.apply(.consumeOrExpel(.left), to: window(2), context: visible) == .done)
    #expect(ids(layout) == [[1, 2], [3]])
  }

  @Test func columnWidthsStepThroughSortedPresetsAndShares() throws {
    let all = context([1])
    let presets = all.settings.scroll.presetColumnWidths.sorted()
    var layout = strip([[1]])
    func width(after change: ColumnWidth) throws -> Double {
      #expect(try layout.apply(.columnWidth(change), to: window(1), context: all) == .done)
      return layout.columns[0].width
    }
    #expect(presets.count == 3)
    #expect(try width(after: .preset(.next)) == presets[2])
    #expect(try width(after: .preset(.next)) == presets[0])
    #expect(try width(after: .preset(.previous)) == presets[2])
    #expect(try width(after: .share(.to(0.9))) == 0.9)
    #expect(try width(after: .preset(.previous)) == presets[2])
    #expect(try width(after: .share(.by(0.5))) == 1)
    #expect(try width(after: .share(.to(0))) == 0.05)
  }

  @Test func maximizingAColumnTogglesBackToItsWidth() throws {
    let all = context([1])
    var layout = strip([[1]], width: 0.4)
    func width(after command: ScrollCommand) throws -> Double {
      #expect(try layout.apply(command, to: window(1), context: all) == .done)
      return layout.columns[0].width
    }
    #expect(try width(after: .maximizeColumn(.toggle)) == 1)
    #expect(try width(after: .maximizeColumn(.on)) == 1)
    #expect(try width(after: .maximizeColumn(.toggle)) == 0.4)
    #expect(try width(after: .maximizeColumn(.off)) == 0.4)
    #expect(try width(after: .maximizeColumn(.on)) == 1)
    #expect(try width(after: .columnWidth(.share(.by(-0.2)))) == 0.8)
    #expect(try width(after: .maximizeColumn(.off)) == 0.8)
    #expect(try width(after: .maximizeColumn(.on)) == 1)
    _ = try layout.apply(.balanceSizes, to: window(1), context: all)
    #expect(layout.columns[0].width == all.settings.scroll.columnWidth)
    #expect(!layout.columns[0].isMaximized)
  }

  @Test func resizingTheWidthChangesTheColumnByPoints() throws {
    let all = context([1, 2])
    var layout = strip([[1], [2]])
    #expect(try layout.apply(.resize(.smart, .by(100)), to: window(1), context: all) == .done)
    #expect(layout.frames(all)[window(1)]?.width == 595)
    #expect(throws: LayoutError.unsupported) {
      try layout.apply(.resize(.height, .by(100)), to: window(1), context: all)
    }
    #expect(try layout.apply(.balanceSizes, to: window(1), context: all) == .done)
    #expect(layout.frames(all)[window(1)]?.width == 495)
  }

  @Test func editsWithoutAColumnAreRefused() {
    var layout = strip([[1]])
    let all = context([1])
    #expect(throws: LayoutError.unsupported) {
      try layout.apply(.orientation([.vertical]), to: window(1), context: all)
    }
    #expect(throws: LayoutError.needsTiledWindow) {
      try layout.apply(.move(.left), to: nil, context: all)
    }
    #expect(throws: LayoutError.needsTiledWindow) {
      try layout.apply(.centerColumn, to: nil, context: all)
    }
  }

  @Test func draggingTheLeftEdgeKeepsTheRightEdgeInPlace() {
    let all = context([1, 2, 3], recent: [2])
    var layout = strip([[1], [2], [3]], width: 0.3)
    layout.arrange(all)
    let laidOut = Rect(x: 303, y: 0, width: 293, height: 600)
    #expect(layout.frames(all)[window(2)] == laidOut)
    layout.resize(
      window(2), from: laidOut, to: Rect(x: 203, y: 0, width: 393, height: 600),
      laidOutAt: laidOut, context: all)
    layout.arrange(all)
    #expect(layout.frames(all)[window(2)] == Rect(x: 203, y: 0, width: 393, height: 600))
    #expect(layout.frames(all)[window(1)]?.maxX == 193)
    #expect(layout.frames(all)[window(3)]?.minX == 606)
  }

  @Test func swappingAndPruningKeepTheViewOnItsColumn() {
    let all = context([1, 2, 3], recent: [3])
    var layout = strip([[1], [2], [3]])
    layout.arrange(all)
    layout.swap(window(3), window(2))
    #expect(ids(layout) == [[1], [3], [2]])
    #expect(layout.anchor == window(2))
    let pruned = layout.pruned(keeping: [window(1), window(3)])
    #expect(ids(pruned) == [[1], [3]])
    #expect(pruned.anchor == nil)
  }
}
