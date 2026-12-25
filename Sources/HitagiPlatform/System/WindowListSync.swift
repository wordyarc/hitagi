import Foundation
import HitagiCore

@MainActor
final class WindowListSync {
  private static let interval = 5.0
  private static let quietPeriod = 0.25

  private var knownWindows: (@MainActor () -> Set<WindowID>?)?
  private let mailbox: MainMailbox
  private let queue: DispatchSerialQueue
  private var reconciler = WindowListReconciler()
  private var schedule = WindowListSchedule()
  private var pending: DispatchWorkItem?
  private var timer: (any DispatchSourceTimer)?

  init(mailbox: MainMailbox, queue: DispatchSerialQueue) {
    self.mailbox = mailbox
    self.queue = queue
  }

  func start(knownWindows: @escaping @MainActor () -> Set<WindowID>?) {
    guard timer == nil else { return }
    self.knownWindows = knownWindows
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(
      deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(250))
    timer.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.requestIfDue() }
    }
    timer.resume()
    self.timer = timer
  }

  func stop() {
    timer?.cancel()
    timer = nil
    knownWindows = nil
    pending?.cancel()
    pending = nil
  }

  func note(_ event: Event) {
    switch event {
    case .appSnapshot(_, let infos, _):
      reconciler.noteReported(infos.map(\.id))
    case .windowCreated(let info):
      reconciler.noteReported([info.id])
      requestSoon()
    case .windowDestroyed(let id):
      reconciler.noteDestroyed(id)
      requestSoon()
    case .windowReplaced(let id, let info):
      reconciler.noteDestroyed(id)
      reconciler.noteReported([info.id])
    case .accessibilityChanged(isGranted: false):
      reconciler.reset()
    case .sessionChanged(isActive: true):
      requestSoon()
    default:
      break
    }
  }

  func noteActivity(_ events: [Event]) {
    schedule.note(events)
  }

  func changes(known: Set<WindowID>, shown: Set<WindowID>, entries: [WindowListEntry])
    -> WindowListChanges
  {
    reconciler.reconcile(
      known: known, shown: shown, entries: entries, ownPID: ProcessID(rawValue: getpid()))
  }

  private func requestSoon() {
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.request() }
    }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietPeriod, execute: work)
  }

  private func requestIfDue() {
    guard schedule.isDue(at: uptimeNanoseconds()) else { return }
    request()
  }

  private func request() {
    pending = nil
    guard timer != nil, let known = knownWindows?() else { return }
    schedule.noteRequest(at: uptimeNanoseconds())
    let mailbox = mailbox
    queue.async {
      guard let entries = WindowList.entries() else {
        Diagnostics.driver.notice("Cannot read the window list")
        return
      }
      mailbox.post(.windowList(known: known, entries: entries))
    }
  }
}
