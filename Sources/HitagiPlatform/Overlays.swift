import AppKit
import HitagiCore

@MainActor
final class Overlays {
  private let covers = ParkingCovers()
  private let tabBars: TabBars
  private let selection = SelectionOutlineWindow()
  private var observer: (any NSObjectProtocol)?

  init(onSelectTab: @escaping @MainActor (WindowID) -> Void) {
    tabBars = TabBars(onSelect: onSelectTab)
  }

  func start() {
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
  }

  func stop() {
    if let observer {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    observer = nil
    covers.show([])
    tabBars.show([])
    selection.show(nil)
  }

  func show(_ covers: [ParkingCover]) {
    self.covers.show(covers)
  }

  func show(_ bars: [TabBar]) {
    tabBars.show(bars)
  }

  func show(_ outline: SelectionOutline?) {
    selection.show(outline)
  }

  private func refresh() {
    covers.refresh()
    tabBars.refresh()
    selection.refresh()
  }
}

@MainActor
final class OverlayWindow {
  let window: NSWindow
  private var isShown = false

  init(_ window: NSWindow) {
    self.window = window
  }

  func show(at frame: Rect, over windows: [WindowID], onScreen: inout OnScreenWindows) {
    let cocoaFrame = CocoaCoordinates.cocoaRect(frame, primaryHeight: Screens.primaryHeight)
    if window.frame != cocoaFrame {
      window.setFrame(cocoaFrame, display: true)
    }
    guard !isShown, onScreen.containsAny(of: windows) else { return }
    window.orderFrontRegardless()
    isShown = true
  }

  func hide() {
    guard isShown else { return }
    window.orderOut(nil)
    isShown = false
  }
}

struct OnScreenWindows {
  private var windows: Set<WindowID>?

  mutating func containsAny(of ids: [WindowID]) -> Bool {
    let windows = self.windows ?? WindowList.onScreen()
    self.windows = windows
    return ids.contains(where: windows.contains)
  }
}
