import Testing

@testable import HitagiCore

struct ClassificationTests {
  func kind(of info: WindowInfo, appHidden: Bool = false, rules: [WindowRule] = []) -> WindowKind? {
    var state = CoreState.make(config: gaplessConfig.with { $0.windowRules = rules })
    if appHidden {
      state.send(.appHiddenChanged(pid, isHidden: true))
    }
    state.send(.windowCreated(info))
    return state.windows[info.id]?.kind
  }

  func reported(
    role: String = "AXWindow", subrole: String = "AXStandardWindow", isMinimized: Bool = false,
    isNativeFullscreen: Bool = false, isModal: Bool = false, isFullscreenButtonEnabled: Bool = true,
    hasButtons: Bool = true
  ) -> WindowInfo {
    WindowInfo(
      id: window(1), pid: pid, role: role, subrole: subrole,
      frame: Rect(x: 0, y: 0, width: 300, height: 200), isMinimized: isMinimized,
      isNativeFullscreen: isNativeFullscreen, isModal: isModal,
      isFullscreenButtonEnabled: isFullscreenButtonEnabled, hasButtons: hasButtons)
  }

  @Test func windowsThatCanGoFullscreenTile() {
    #expect(kind(of: reported()) == .tiling)
  }

  @Test func windowsWithoutAnEnabledFullscreenButtonFloat() {
    #expect(kind(of: reported(isFullscreenButtonEnabled: false)) == .floating)
  }

  @Test func modalWindowsFloat() {
    #expect(kind(of: reported(isModal: true)) == .floating)
  }

  @Test(arguments: ["AXDialog", "AXSystemDialog", "AXFloatingWindow"])
  func dialogsAndPanelsFloat(_ subrole: String) {
    #expect(kind(of: reported(subrole: subrole)) == .floating)
  }

  @Test(arguments: ["AXDialog", "AXSystemDialog", "AXFloatingWindow"])
  func panelsWithoutButtonsAreNotManaged(_ subrole: String) {
    #expect(kind(of: reported(subrole: subrole, hasButtons: false)) == nil)
    #expect(kind(of: reported(subrole: subrole, isModal: true, hasButtons: false)) == .floating)
  }

  @Test func standardWindowsWithoutButtonsFloat() {
    #expect(
      kind(of: reported(isFullscreenButtonEnabled: false, hasButtons: false)) == .floating)
  }

  @Test(arguments: [(WindowRule.Action.tile, WindowKind.tiling), (.float, .floating)])
  func rulesManagePanelsWithoutButtons(_ action: WindowRule.Action, _ expected: WindowKind) {
    let rules = [WindowRule(subrole: "AXDialog", actions: [action])]
    #expect(kind(of: reported(subrole: "AXDialog", hasButtons: false), rules: rules) == expected)
  }

  @Test(arguments: [("AXSheet", "AXStandardWindow"), ("AXWindow", "AXUnknown")])
  func elementsThatAreNotWindowsAreNotManaged(_ role: String, _ subrole: String) {
    #expect(kind(of: reported(role: role, subrole: subrole)) == nil)
  }

  @Test func nativeFullscreenWindowsTileThoughTheirButtonsAreDisabled() {
    #expect(
      kind(of: reported(isNativeFullscreen: true, isFullscreenButtonEnabled: false)) == .tiling)
  }

  @Test func minimizedWindowsReportedAsDialogsTile() {
    #expect(kind(of: reported(subrole: "AXDialog", isMinimized: true)) == .tiling)
    #expect(
      kind(of: reported(subrole: "AXDialog", isMinimized: true, isFullscreenButtonEnabled: false))
        == .floating)
  }

  @Test func windowsOfHiddenAppsReportedAsDialogsTile() {
    #expect(kind(of: reported(subrole: "AXDialog"), appHidden: true) == .tiling)
    #expect(kind(of: reported(subrole: "AXDialog")) == .floating)
  }

  @Test func rulesSeeTheSubroleOfTheVisibleWindow() {
    let rules = [WindowRule(subrole: "AXStandardWindow", actions: [.float])]
    #expect(kind(of: reported(subrole: "AXDialog", isMinimized: true), rules: rules) == .floating)
  }

  @Test func ignoredWindowsAreNotManaged() {
    #expect(
      kind(of: reported(), rules: [WindowRule(appName: "Example", actions: [.ignore])]) == nil)
    #expect(
      kind(of: reported(), rules: [WindowRule(appName: "Other", actions: [.ignore])]) == .tiling)
  }

  @Test func tileRulesTileWindowsThatWouldFloat() {
    let rules = [WindowRule(bundleID: "com.example.app", actions: [.tile])]
    #expect(kind(of: reported(subrole: "AXDialog"), rules: rules) == .tiling)
  }
}
