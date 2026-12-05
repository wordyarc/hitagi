import AppKit
import HitagiCore

@MainActor
enum Screens {
  static var primaryHeight: Double {
    Double(NSScreen.screens.first?.frame.maxY ?? 0)
  }

  static func monitors() -> [Monitor] {
    let height = primaryHeight
    return NSScreen.screens.compactMap { screen in
      let key = NSDeviceDescriptionKey("NSScreenNumber")
      guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
      let display = CGDirectDisplayID(number.uint32Value)
      return Monitor(
        id: monitorID(of: display),
        name: screen.localizedName,
        frame: CocoaCoordinates.rect(screen.frame, primaryHeight: height),
        visibleFrame: CocoaCoordinates.rect(screen.visibleFrame, primaryHeight: height),
        isMain: display == CGMainDisplayID()
      )
    }
  }

  static func mouseLocation() -> Point {
    CocoaCoordinates.point(NSEvent.mouseLocation, primaryHeight: primaryHeight)
  }

  private static func monitorID(of display: CGDirectDisplayID) -> MonitorID {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
      let string = CFUUIDCreateString(nil, uuid)
    else { return MonitorID(rawValue: "display-\(display)") }
    return MonitorID(rawValue: string as String)
  }
}
