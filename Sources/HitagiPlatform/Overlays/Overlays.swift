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
  private static let retryDelays = [0.02, 0.05, 0.1, 0.25, 0.5]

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
    reveal(over: windows, generation: generation, retryDelays: Self.retryDelays[...])
  }

  func hide() {
    generation += 1
    guard isShown else { return }
    window.orderOut(nil)
    isShown = false
  }

  private func reveal(
    over windows: [WindowID], generation: Int, retryDelays: ArraySlice<Double>
  ) {
    guard self.generation == generation else { return }
    onScreen.check(windows) { [weak self] isAnyShown in
      guard let self, self.generation == generation else { return }
      if isAnyShown {
        window.orderFrontRegardless()
        isShown = true
      } else if let delay = retryDelays.first {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
          self?.reveal(
            over: windows, generation: generation, retryDelays: retryDelays.dropFirst())
        }
      }
    }
  }
}

@MainActor
final class OnScreenWindows {
  private struct Request {
    var windows: [WindowID]
    var completion: @MainActor (Bool) -> Void
  }

  private let queue = DispatchSerialQueue(label: "hitagi.overlays", qos: .userInitiated)
  private var waiting: [Request] = []
  private var listing: [Request] = []

  func check(_ windows: [WindowID], then completion: @escaping @MainActor (Bool) -> Void) {
    waiting.append(Request(windows: windows, completion: completion))
    listIfNeeded()
  }

  private func listIfNeeded() {
    guard listing.isEmpty, !waiting.isEmpty else { return }
    listing = waiting
    waiting = []
    queue.async { [weak self] in
      let shown = WindowList.onScreen()
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.answer(with: shown) }
      }
    }
  }

  private func answer(with shown: Set<WindowID>) {
    let requests = listing
    listing = []
    for request in requests {
      request.completion(request.windows.contains(where: shown.contains))
    }
    listIfNeeded()
  }
}
