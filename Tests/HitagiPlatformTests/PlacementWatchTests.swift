import HitagiCore
import Testing

@testable import HitagiPlatform

struct PlacementWatchTests {
  private let tile = Rect(x: 0, y: 0, width: 500, height: 600)
  private let zoomed = Rect(x: 0, y: 0, width: 1000, height: 600)
  private let moved = Rect(x: 200, y: 90, width: 500, height: 600)
  private let late = PlacementWatch.responseTime

  private func watch(at time: UInt64 = 0) -> PlacementWatch {
    PlacementWatch(tile, isHidden: false, at: time)
  }

  @Test func windowsWithinAPointAreInPlace() {
    #expect(!watch().isAway(Rect(x: 1, y: 0, width: 499, height: 600)))
    #expect(watch().isAway(Rect(x: 2, y: 0, width: 500, height: 600)))
  }

  @Test func aSizeTheAppAnswersWithIsAccepted() {
    var watch = watch()
    let constrained = Rect(x: 0, y: 0, width: 497, height: 590)
    watch.noteObserved(constrained, at: late - 1)
    #expect(!watch.isAway(constrained))
    #expect(watch.isAway(zoomed))
  }

  @Test func aLaterResizeIsNotAnAnswer() {
    var watch = watch()
    watch.noteObserved(zoomed, at: late)
    #expect(watch.isAway(zoomed))
  }

  @Test func aMoveIsNeverAnAnswerToTheFirstPlacement() {
    var watch = watch()
    watch.noteObserved(moved, at: 1)
    #expect(watch.isAway(moved))
  }

  @Test func anAppThatInsistsOnTheSameFrameKeepsIt() {
    var watch = watch()
    let isReturned = watch.takeReturn(from: moved, at: late)
    watch = watch.replaced(by: self.watch(at: late))
    watch.noteObserved(moved, at: late + 1)
    #expect(isReturned)
    #expect(!watch.isAway(moved))
  }

  @Test func reachingThePlaceForgetsTheAcceptedFrame() {
    var watch = watch()
    let constrained = Rect(x: 0, y: 0, width: 497, height: 600)
    watch.noteObserved(constrained, at: 1)
    watch.noteObserved(tile, at: 2)
    #expect(watch.isAway(constrained))
  }

  @Test func anAppThatKeepsMovingAwayIsLeftAlone() {
    var watch = watch()
    var returns = 0
    for round in 1...10 {
      let time = UInt64(round) * late
      let stray = Rect(x: Double(round) * 10, y: 0, width: 500, height: 600)
      watch.noteObserved(stray, at: time)
      if watch.takeReturn(from: stray, at: time) {
        returns += 1
        watch = watch.replaced(by: self.watch(at: time))
      }
      if round == 4 {
        #expect(returns == PlacementWatch.maximumReturns)
      }
      if returns > PlacementWatch.maximumReturns { break }
    }
    #expect(returns == PlacementWatch.maximumReturns + 1)
  }

  @Test func anotherPlacementStartsOver() {
    var watch = watch()
    for _ in 0..<PlacementWatch.maximumReturns {
      _ = watch.takeReturn(from: moved, at: 1)
    }
    let isExhausted = !watch.takeReturn(from: moved, at: 1)
    watch = watch.replaced(by: PlacementWatch(zoomed, isHidden: false, at: 2))
    let isReturned = watch.takeReturn(from: moved, at: 3)
    #expect(isExhausted)
    #expect(isReturned)
  }

  @Test func hiddenWindowsStrayOnlySideways() {
    let hidden = PlacementWatch(
      Rect(x: 999, y: 599, width: 500, height: 600), isHidden: true, at: 0)
    #expect(!hidden.isAway(Rect(x: 999, y: 572, width: 480, height: 600)))
    #expect(hidden.isAway(Rect(x: 900, y: 572, width: 500, height: 600)))
  }

  @Test func hiddenWindowsThatReappearAtOnceAreAway() {
    var hidden = PlacementWatch(
      Rect(x: 999, y: 599, width: 500, height: 600), isHidden: true, at: 0)
    hidden.noteObserved(moved, at: 1)
    #expect(hidden.isAway(moved))
  }
}
