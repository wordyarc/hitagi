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
  private var windows: [Key: NSWindow] = [:]
  private var shown: Set<Key> = []
  private var observer: (any NSObjectProtocol)?

  func start() {
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.apply() }
    }
  }

  func stop() {
    if let observer {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    observer = nil
    show([])
  }

  func show(_ covers: [ParkingCover]) {
    self.covers = covers
    apply()
  }

  private func apply() {
    let wanted = Set(covers.map(Key.init))
    for key in shown.subtracting(wanted) {
      windows[key]?.orderOut(nil)
      shown.remove(key)
    }
    let onScreen = covers.allSatisfy { shown.contains(Key($0)) } ? [] : WindowList.onScreen()
    let height = Screens.primaryHeight
    for cover in covers {
      let key = Key(cover)
      let window = windows[key] ?? Self.makeWindow()
      windows[key] = window
      window.setFrame(
        CocoaCoordinates.cocoaRect(cover.frame, primaryHeight: height), display: false)
      if !shown.contains(key), cover.windows.contains(where: onScreen.contains) {
        window.orderFrontRegardless()
        shown.insert(key)
      }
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
