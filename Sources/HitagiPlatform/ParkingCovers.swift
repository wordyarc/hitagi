import AppKit
import HitagiCore

@MainActor
final class ParkingCovers {
  private struct Key: Hashable {
    var monitor: MonitorID
    var side: Direction

    init(_ cover: ParkingCover) {
      monitor = cover.monitor
      side = cover.side
    }
  }

  private var covers: [ParkingCover] = []
  private var windows: [Key: OverlayWindow] = [:]

  func show(_ covers: [ParkingCover]) {
    self.covers = covers
    refresh()
  }

  func refresh() {
    let wanted = Set(covers.map(Key.init))
    for (key, window) in windows where !wanted.contains(key) {
      window.hide()
    }
    var onScreen = OnScreenWindows()
    for cover in covers {
      let key = Key(cover)
      let window = windows[key] ?? OverlayWindow(Self.makeWindow())
      windows[key] = window
      window.show(at: cover.frame, over: cover.windows, onScreen: &onScreen)
    }
  }

  private static func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isOpaque = true
    window.backgroundColor = .black
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.animationBehavior = .none
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.utilityWindow)) - 1)
    window.collectionBehavior = [.stationary, .ignoresCycle]
    return window
  }
}
