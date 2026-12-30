import AppKit
import HitagiCore

@MainActor
final class Overlays {
  private let covers: ParkingCovers
  private let tabBars: TabBars
  private let selection: SelectionOutlineOverlay
  private var observer: (any NSObjectProtocol)?

  init(onSelectTab: @escaping @MainActor (WindowID) -> Void) {
    let onScreen = OnScreenWindows()
    covers = ParkingCovers(onScreen: onScreen)
    tabBars = TabBars(onScreen: onScreen, onSelect: onSelectTab)
    selection = SelectionOutlineOverlay(onScreen: onScreen)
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
  private let onScreen: OnScreenWindows
  private var isShown = false
  private var generation = 0

  init(_ window: NSWindow, onScreen: OnScreenWindows) {
    self.window = window
    self.onScreen = onScreen
  }

  func show(at frame: Rect, over windows: [WindowID]) {
    let cocoaFrame = CocoaCoordinates.cocoaRect(frame, primaryHeight: Screens.primaryHeight)
    if window.frame != cocoaFrame {
      window.setFrame(cocoaFrame, display: true)
    }
    guard !isShown else { return }
    generation += 1
    let generation = generation
    onScreen.whenAnyIsShown(windows) { [weak self] in
      guard let self, self.generation == generation, !self.isShown else { return }
      self.window.orderFrontRegardless()
      self.isShown = true
    }
  }

  func hide() {
    generation += 1
    guard isShown else { return }
    window.orderOut(nil)
    isShown = false
  }
}

@MainActor
final class OnScreenWindows {
  private struct Request {
    var windows: [WindowID]
    var reveal: @MainActor () -> Void
  }

  private let queue = DispatchSerialQueue(label: "hitagi.overlays", qos: .userInitiated)
  private var waiting: [Request] = []
  private var listing: [Request] = []

  func whenAnyIsShown(_ windows: [WindowID], then reveal: @escaping @MainActor () -> Void) {
    waiting.append(Request(windows: windows, reveal: reveal))
    listIfNeeded()
  }

  private func listIfNeeded() {
    guard listing.isEmpty, !waiting.isEmpty else { return }
    listing = waiting
    waiting = []
    queue.async { [weak self] in
      let shown = WindowList.onScreen()
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.reveal(among: shown) }
      }
    }
  }

  private func reveal(among shown: Set<WindowID>) {
    let requests = listing
    listing = []
    for request in requests where request.windows.contains(where: shown.contains) {
      request.reveal()
    }
    listIfNeeded()
  }
}
