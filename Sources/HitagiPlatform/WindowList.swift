import CoreGraphics
import Foundation
import HitagiCore

struct WindowListEntry: Hashable, Sendable {
  var id: WindowID
  var pid: ProcessID
  var layer: Int
  var isOnScreen: Bool
}

enum WindowList {
  static func entries() -> [WindowListEntry] {
    let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
      return []
    }
    return list.compactMap(entry)
  }

  static func level(of window: WindowID) -> Int? {
    let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.rawValue)
    return ((list as? [[String: Any]])?.first).flatMap(entry)?.layer
  }

  static func entry(_ info: [String: Any]) -> WindowListEntry? {
    guard let number = info[kCGWindowNumber as String] as? NSNumber,
      let pid = info[kCGWindowOwnerPID as String] as? NSNumber,
      let layer = info[kCGWindowLayer as String] as? NSNumber
    else { return nil }
    return WindowListEntry(
      id: WindowID(rawValue: number.uint32Value),
      pid: ProcessID(rawValue: pid.int32Value),
      layer: layer.intValue,
      isOnScreen: (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
    )
  }
}
