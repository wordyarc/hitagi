import Dispatch
import HitagiCore
import Synchronization

@MainActor
final class Presenter {
  var onStatusChange: ((Status) -> Void)?
  private nonisolated let pending = Mutex<Presentation?>(nil)
  private let overlays: Overlays?
  private let latency: LatencyRecorder
  private var displayed: Presentation?
  private var isStopped = false

  init(overlays: Overlays?, latency: LatencyRecorder) {
    self.overlays = overlays
    self.latency = latency
  }

  nonisolated func submit(_ presentation: Presentation) {
    let schedule = pending.withLock { pending in
      defer { pending = presentation }
      return pending == nil
    }
    if schedule {
      DispatchQueue.main.async { [weak self] in self?.displayLatest() }
    }
  }

  func stop() {
    isStopped = true
    overlays?.stop()
  }

  func displayLatest() {
    let next = pending.withLock { pending in
      defer { pending = nil }
      return pending
    }
    guard !isStopped, let next, next != displayed else { return }
    let start = uptimeNanoseconds()
    let previous = displayed
    displayed = next
    if next.covers != previous?.covers { overlays?.show(next.covers) }
    if next.tabBars != previous?.tabBars { overlays?.show(next.tabBars) }
    if next.selection != previous?.selection { overlays?.show(next.selection) }
    if next.status != previous?.status { onStatusChange?(next.status) }
    latency.record(.present, since: start)
  }
}
