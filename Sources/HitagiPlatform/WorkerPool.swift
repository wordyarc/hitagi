import AppKit
import HitagiCore

@MainActor
final class WorkerPool {
  private static let initialFocusTimeout = 1.0

  private let mailbox: MainMailbox
  private let focusRevisions: FocusRevisions
  private let latency: LatencyMonitor
  private let axQueue: DispatchSerialQueue
  private let isReadOnly: Bool
  private var workers: [ProcessID: AppWorker] = [:]
  private var adoptsSystemFocus = true
  private var isClosed = false
  private(set) var isRunning = false

  init(
    mailbox: MainMailbox, focusRevisions: FocusRevisions, latency: LatencyMonitor,
    axQueue: DispatchSerialQueue, isReadOnly: Bool
  ) {
    self.mailbox = mailbox
    self.focusRevisions = focusRevisions
    self.latency = latency
    self.axQueue = axQueue
    self.isReadOnly = isReadOnly
  }

  func contains(_ pid: ProcessID) -> Bool {
    workers[pid] != nil
  }

  func start() {
    guard !isRunning, !isClosed else { return }
    isRunning = true
    for app in NSWorkspace.shared.runningApplications where app.isManageable(eagerly: true) {
      startWorker(for: app)
    }
    adoptsSystemFocus = true
    if let frontmost = NSWorkspace.shared.frontmostApplication {
      workers[ProcessID(rawValue: frontmost.processIdentifier)]?.reportActivation(
        stamp: focusRevisions.lastApplied)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.initialFocusTimeout) { [weak self] in
      MainActor.assumeIsolated { self?.adoptsSystemFocus = false }
    }
  }

  func stop() {
    isRunning = false
    for worker in workers.values {
      worker.stop()
    }
    workers = [:]
  }

  func close(then completion: @escaping @MainActor @Sendable () -> Void) {
    isClosed = true
    let group = DispatchGroup()
    for worker in workers.values {
      group.enter()
      worker.barrier { group.leave() }
    }
    group.notify(queue: .main) {
      MainActor.assumeIsolated { completion() }
    }
  }

  func handle(_ change: AppChange) {
    switch change {
    case .launched(let app):
      guard app.isManageable(eagerly: true) else { return }
      mailbox.post(.appLaunched(App(app)))
      startWorker(for: app)
    case .terminated(let pid):
      workers.removeValue(forKey: pid)?.stop()
      mailbox.post(.appTerminated(pid))
    case .activated(let pid):
      if workers[pid] == nil {
        adopt(pid)
      }
      workers[pid]?.reportActivation(stamp: focusRevisions.lastApplied)
    }
  }

  func refresh(_ pid: ProcessID) {
    if let worker = workers[pid] {
      worker.submit([.requestSnapshot(pid)])
    } else {
      adopt(pid)
    }
  }

  func noteFocusObserved() {
    adoptsSystemFocus = false
  }

  func deliver(_ effects: [ProcessID: [Effect]], trace: LatencyTrace?) {
    var batches: [(AppWorker, [Effect])] = []
    for (pid, effects) in effects.sorted(by: { $0.key < $1.key }) {
      let worker = workers[pid]
      var submitted: [Effect] = []
      for effect in effects {
        if case .focus(_, _, let revision) = effect {
          focusRevisions.request(revision)
          if adoptsSystemFocus || worker == nil {
            focusRevisions.markApplied(revision)
            continue
          }
        }
        if isReadOnly {
          Diagnostics.driver.debug("Would apply \(String(describing: effect), privacy: .public)")
        }
        submitted.append(effect)
      }
      if let worker, !submitted.isEmpty {
        batches.append((worker, submitted))
      }
    }
    if let trace, !batches.isEmpty {
      latency.begin(trace, workers: batches.count)
    }
    for (worker, effects) in batches {
      worker.submit(effects, trace: trace)
    }
  }

  func releaseFocus(_ revision: Revision) {
    focusRevisions.request(revision)
    guard !adoptsSystemFocus, !isReadOnly else {
      focusRevisions.markApplied(revision)
      return
    }
    axQueue.async { [focusRevisions] in
      if !focusRevisions.isSuperseded(revision) {
        do throws(AXFailure) {
          try AX.activateOwnApplication()
        } catch {
          Diagnostics.driver.notice("Cannot release the focus: AX error \(error.code.rawValue)")
        }
      }
      focusRevisions.markApplied(revision)
    }
  }

  private func adopt(_ pid: ProcessID) {
    guard isRunning, let app = NSRunningApplication(processIdentifier: pid.rawValue),
      app.isManageable(eagerly: false)
    else { return }
    mailbox.post(.appLaunched(App(app)))
    startWorker(for: app)
  }

  private func startWorker(for app: NSRunningApplication) {
    let pid = ProcessID(rawValue: app.processIdentifier)
    guard isRunning, !isClosed, workers[pid] == nil, !app.isTerminated else { return }
    let worker = AppWorker(
      application: app,
      events: mailbox,
      focusRevisions: focusRevisions,
      latency: latency,
      isReadOnly: isReadOnly
    )
    workers[pid] = worker
    worker.start()
  }
}

extension NSRunningApplication {
  func isManageable(eagerly: Bool) -> Bool {
    guard processIdentifier > 0, processIdentifier != getpid(), !isTerminated else {
      return false
    }
    switch activationPolicy {
    case .regular: return true
    case .accessory: return !eagerly
    default: return false
    }
  }
}

extension App {
  init(_ app: NSRunningApplication) {
    self.init(
      pid: ProcessID(rawValue: app.processIdentifier),
      bundleID: app.bundleIdentifier,
      name: app.localizedName ?? "",
      isHidden: app.isHidden
    )
  }
}
