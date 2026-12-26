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
  private var exitWatches: [ProcessID: ExitWatch] = [:]
  private var accessibilityObservations: [NSKeyValueObservation] = []
  private var assistiveTechnologyActive = false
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
    if !isReadOnly {
      let keys = [\NSWorkspace.isVoiceOverEnabled, \.isSwitchControlEnabled]
      accessibilityObservations = keys.map { key in
        NSWorkspace.shared.observe(key) { @Sendable [weak self] _, _ in
          DispatchQueue.main.async { self?.updateAssistiveTechnology() }
        }
      }
      updateAssistiveTechnology()
    }
    for app in NSWorkspace.shared.runningApplications where app.isManagedAtLaunch {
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

  private func updateAssistiveTechnology() {
    let active = NSWorkspace.shared.usesAssistiveTechnology
    guard active != assistiveTechnologyActive else { return }
    assistiveTechnologyActive = active
    for worker in workers.values {
      worker.setAssistiveTechnologyActive(active)
    }
  }

  func stop(waitingWith group: DispatchGroup? = nil) {
    isRunning = false
    accessibilityObservations = []
    for worker in workers.values {
      group?.enter()
      worker.stop { group?.leave() }
    }
    workers = [:]
    exitWatches = [:]
  }

  func close(then completion: @escaping @MainActor @Sendable () -> Void) {
    isClosed = true
    let group = DispatchGroup()
    stop(waitingWith: group)
    group.notify(queue: .main) {
      MainActor.assumeIsolated { completion() }
    }
  }

  func handle(_ change: AppChange) {
    switch change {
    case .launched(let app):
      guard app.isManagedAtLaunch else { return }
      mailbox.post(.appLaunched(App(app)))
      startWorker(for: app)
    case .terminated(let pid):
      exitWatches[pid] = nil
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
      worker.submit([.snapshot])
    } else {
      adopt(pid)
    }
  }

  func noteFocusObserved() {
    adoptsSystemFocus = false
  }

  func deliver(_ effects: [ProcessID: [AppEffect]], trace: LatencyTrace?) {
    var batches: [(AppWorker, [AppEffect])] = []
    for (pid, effects) in effects.sorted(by: { $0.key < $1.key }) {
      let worker = workers[pid]
      var submitted: [AppEffect] = []
      for effect in effects {
        if case .focus(_, let revision) = effect {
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
      app.isManageable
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
      isReadOnly: isReadOnly,
      assistiveTechnologyActive: assistiveTechnologyActive
    )
    workers[pid] = worker
    worker.start()
    exitWatches[pid] = ExitWatch(pid) { [weak self] in
      self?.handle(.terminated(pid))
    }
  }
}

extension NSWorkspace {
  var usesAssistiveTechnology: Bool {
    isVoiceOverEnabled || isSwitchControlEnabled
  }
}

extension NSRunningApplication {
  var isManageable: Bool {
    guard processIdentifier > 0, processIdentifier != getpid(), !isTerminated else {
      return false
    }
    return activationPolicy == .regular || activationPolicy == .accessory
  }

  var isManagedAtLaunch: Bool {
    isManageable && activationPolicy == .regular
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
