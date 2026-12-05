import Testing

@testable import HitagiCore

struct ClassificationTests {
  func kind(of info: WindowInfo, appHidden: Bool = false) -> WindowKind? {
    var state = CoreState.make()
    if appHidden {
      state.send(.appHiddenChanged(pid, isHidden: true))
    }
    state.send(.windowCreated(info))
    return state.windows[info.id]?.kind
  }

  func window(
    subrole: String = "AXStandardWindow", isMinimized: Bool = false, isFullscreen: Bool = false,
    isFullscreenButtonEnabled: Bool = true
  ) -> WindowInfo {
    WindowInfo(
      id: HitagiCoreTests.window(1), pid: pid, subrole: subrole,
      frame: Rect(x: 0, y: 0, width: 300, height: 200), isMinimized: isMinimized,
      isFullscreen: isFullscreen, isFullscreenButtonEnabled: isFullscreenButtonEnabled)
  }

  @Test func windowsThatCanGoFullscreenTile() {
    #expect(kind(of: window()) == .tiling)
  }

  @Test func windowsWithoutAnEnabledFullscreenButtonFloat() {
    #expect(kind(of: window(isFullscreenButtonEnabled: false)) == .floating)
  }

  @Test func nativeFullscreenWindowsTileThoughTheirButtonsAreDisabled() {
    #expect(kind(of: window(isFullscreen: true, isFullscreenButtonEnabled: false)) == .tiling)
  }

  @Test func minimizedWindowsReportedAsDialogsTile() {
    #expect(kind(of: window(subrole: "AXDialog", isMinimized: true)) == .tiling)
    #expect(
      kind(of: window(subrole: "AXDialog", isMinimized: true, isFullscreenButtonEnabled: false))
        == .floating)
  }

  @Test func windowsOfHiddenAppsReportedAsDialogsTile() {
    #expect(kind(of: window(subrole: "AXDialog"), appHidden: true) == .tiling)
    #expect(kind(of: window(subrole: "AXDialog")) == .floating)
  }

  @Test func rulesSeeTheSubroleOfTheVisibleWindow() {
    var state = CoreState.make()
    state.config.windowRules = [WindowRule(subrole: "AXStandardWindow", actions: [.float])]
    state.send(.windowCreated(window(subrole: "AXDialog", isMinimized: true)))
    #expect(state.windows[HitagiCoreTests.window(1)]?.kind == .floating)
  }
}
