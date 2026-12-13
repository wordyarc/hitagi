import ApplicationServices
import HitagiCore

enum TabPresence: Hashable, Sendable {
  case listed
  case unlisted
  case gone
}

struct NativeTab: Hashable, Sendable {
  var title: String
  var isSelected: Bool
}

enum NativeTabs {
  static func previousTab(
    among peers: [WindowID: TabPresence], isTab: Bool, inTabBar: Set<WindowID> = []
  ) -> WindowID? {
    let away = peers.filter { id, presence in
      switch presence {
      case .gone: true
      case .unlisted: isTab
      case .listed: isTab && inTabBar.contains(id)
      }
    }.keys
    if away.count == 1 {
      return away.first
    }
    let listed = away.filter(inTabBar.contains)
    return listed.count == 1 ? listed.first : nil
  }

  static func absorbed(_ titles: [WindowID: String], into tabs: [NativeTab]) -> [WindowID] {
    let background = Set(tabs.filter { !$0.isSelected }.map(\.title))
    return titles.filter { background.contains($0.value) }.keys.sorted()
  }

  static func read(_ buttons: [AXUIElement]) throws(AXFailure) -> [NativeTab] {
    var tabs: [NativeTab] = []
    for button in buttons {
      let values = try button.values(of: [kAXTitleAttribute, kAXValueAttribute])
      tabs.append(
        NativeTab(title: AX.string(values[0]) ?? "", isSelected: AX.bool(values[1]) == true))
    }
    return tabs
  }
}

extension WindowInfo {
  var canBeTab: Bool {
    subrole == kAXStandardWindowSubrole && !isMinimized
  }
}

extension AXUIElement {
  func nativeTabButtons() throws(AXFailure) -> [AXUIElement] {
    for child in AX.elements(try value(of: kAXChildrenAttribute)) {
      if AX.string(try child.value(of: kAXRoleAttribute)) == kAXTabGroupRole {
        return AX.elements(try child.value(of: kAXTabsAttribute))
      }
    }
    return []
  }

  func nativeTabs() throws(AXFailure) -> [NativeTab] {
    try NativeTabs.read(nativeTabButtons())
  }
}
