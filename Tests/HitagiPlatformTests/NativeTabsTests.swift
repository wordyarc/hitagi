import HitagiCore
import Testing

@testable import HitagiPlatform

struct NativeTabsTests {
  let first = WindowID(rawValue: 1)
  let second = WindowID(rawValue: 2)

  @Test func aClosedPeerIsThePreviousTabWithoutTabEvidence() {
    #expect(
      NativeTabs.previousTab(among: [first: .gone, second: .listed], isTab: false) == first)
  }

  @Test func anUnlistedPeerIsThePreviousTabOnlyForATab() {
    #expect(NativeTabs.previousTab(among: [first: .unlisted], isTab: false) == nil)
    #expect(NativeTabs.previousTab(among: [first: .unlisted], isTab: true) == first)
  }

  @Test func listedPeersAreSeparateWindows() {
    #expect(NativeTabs.previousTab(among: [first: .listed], isTab: true) == nil)
  }

  @Test func twoAwayPeersAreAmbiguousUnlessTheTabBarListsOne() {
    let peers: [WindowID: TabPresence] = [first: .unlisted, second: .gone]
    #expect(NativeTabs.previousTab(among: peers, isTab: true) == nil)
    #expect(NativeTabs.previousTab(among: peers, isTab: true, inTabBar: [first]) == first)
  }

  @Test func aListedPeerInTheTabBarIsLeaving() {
    let peers: [WindowID: TabPresence] = [first: .listed, second: .listed]
    #expect(NativeTabs.previousTab(among: peers, isTab: true, inTabBar: [second]) == second)
    #expect(NativeTabs.previousTab(among: peers, isTab: false, inTabBar: [second]) == nil)
  }

  @Test func windowsTitledLikeABackgroundTabWereMerged() {
    let tabs = [
      NativeTab(title: "Downloads", isSelected: true),
      NativeTab(title: "Documents", isSelected: false),
    ]
    let third = WindowID(rawValue: 3)
    #expect(
      NativeTabs.absorbed([first: "Documents", second: "Downloads", third: "Music"], into: tabs)
        == [first])
  }

  @Test func onlyStandardWindowsOutOfTheDockCanBeTabs() {
    let frame = Rect(x: 0, y: 0, width: 100, height: 100)
    let pid = ProcessID(rawValue: 1)
    #expect(WindowInfo(id: first, pid: pid, frame: frame).canBeTab)
    #expect(!WindowInfo(id: first, pid: pid, subrole: "AXDialog", frame: frame).canBeTab)
    #expect(!WindowInfo(id: first, pid: pid, frame: frame, isMinimized: true).canBeTab)
    #expect(WindowInfo(id: first, pid: pid, frame: frame, isNativeFullscreen: true).canBeTab)
  }
}
