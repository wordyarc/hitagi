import AppKit
import HitagiCore

@MainActor
final class WorkerRegistry {
  private let inbox: EventInbox
  nonisolated let focusRevisions: FocusRevisions
  nonisolated let latency: LatencyRecorder
  nonisolated let axQueue: DispatchSerialQueue
  nonisolated let observesOnly: Bool
  private var workers: [ProcessID: AppWorker] = [:]
  private var exitWatchers: [ProcessID: ExitWatcher] = [:]
  private var assistiveTechnologyObservations: [NSKeyValueObservation] = []
  private var isAssistiveTechnologyActive = false
  private let stopping = DispatchGroup()
  private var isClosed = false
  private(set) var isRunning = false

  init(
    inbox: EventInbox, focusRevisions: FocusRevisions, latency: LatencyRecorder,
    axQueue: DispatchSerialQueue, observesOnly: Bool
  ) {
    self.inbox = inbox
    self.focusRevisions = focusRevisions
    self.latency = latency
    self.axQueue = axQueue
    self.observesOnly = observesOnly
  }

  func accessibilityChanged(_ granted: Bool) {
    guard !isClosed else { return }
    if granted { start() }
    inbox.post(.accessibilityChanged(isGranted: granted))
    if !granted { stop() }
  }

  private func start() {
    guard !isRunning, !isClosed else { return }
    isRunning = true
    if !observesOnly {
      let keys = [\NSWorkspace.isVoiceOverEnabled, \.isSwitchControlEnabled]
      assistiveTechnologyObservations = keys.map { key in
        NSWorkspace.shared.observe(key) { @Sendable [weak self] _, _ in
          DispatchQueue.main.async { self?.updateAssistiveTechnology() }
        }
      }
      updateAssistiveTechnology()
    }
    for app in NSWorkspace.shared.runningApplications where app.isManagedAtLaunch {
      startWorker(for: app)
    }
    if let frontmost = NSWorkspace.shared.frontmostApplication {
      workers[ProcessID(rawValue: frontmost.processIdentifier)]?.reportActivation(
        afterRevision: focusRevisions.lastApplied)
    }
  }

  private func updateAssistiveTechnology() {
    let active = NSWorkspace.shared.usesAssistiveTechnology
    guard active != isAssistiveTechnologyActive else { return }
    isAssistiveTechnologyActive = active
    for worker in workers.values {
      worker.setAssistiveTechnologyActive(active)
    }
  }

  private func retire(_ worker: AppWorker) {
    stopping.enter()
    let stop: @Sendable () -> Void = { [stopping] in
      worker.stop { stopping.leave() }
    }
    if isClosed {
      stop()
    } else {
      inbox.post(.detach(worker.events, then: stop))
    }
  }

  private func stop() {
    isRunning = false
    assistiveTechnologyObservations = []
    for worker in workers.values {
      retire(worker)
    }
    workers = [:]
    exitWatchers = [:]
  }

  func prepareToClose() {
    isClosed = true
    exitWatchers = [:]
  }

  func close(then completion: @escaping @MainActor @Sendable () -> Void) {
    prepareToClose()
    stop()
    stopping.notify(queue: .main) {
      MainActor.assumeIsolated { completion() }
    }
  }

  func handle(_ change: AppChange) {
    guard !isClosed else { return }
    switch change {
    case .launched(let app):
      guard app.isManagedAtLaunch else { return }
      inbox.post(.appLaunched(App(app)))
      startWorker(for: app)
    case .terminated(let pid):
      exitWatchers[pid] = nil
      if let worker = workers.removeValue(forKey: pid) { retire(worker) }
      inbox.post(.appTerminated(pid))
    case .activated(let pid):
      if workers[pid] == nil {
        adopt(pid)
      }
      workers[pid]?.reportActivation(afterRevision: focusRevisions.lastApplied)
    }
  }

  func adopt(_ pid: ProcessID) {
    guard isRunning, !isClosed, workers[pid] == nil,
      let app = NSRunningApplication(processIdentifier: pid.rawValue), app.isManageable
    else { return }
    inbox.post(.appLaunched(App(app)))
    startWorker(for: app)
  }

  private func startWorker(for app: NSRunningApplication) {
    let pid = ProcessID(rawValue: app.processIdentifier)
    guard isRunning, !isClosed, workers[pid] == nil, !app.isTerminated else { return }
    let worker = AppWorker(
      application: app,
      eventInbox: inbox,
      focusRevisions: focusRevisions,
      latency: latency,
      observesOnly: observesOnly,
      isAssistiveTechnologyActive: isAssistiveTechnologyActive
    )
    workers[pid] = worker
    inbox.post(.attach(worker))
    worker.start()
    exitWatchers[pid] = ExitWatcher(pid) { [weak self, weak worker] in
      guard let self, let worker, workers[pid] === worker else { return }
      handle(.terminated(pid))
    }
  }
}

protocol WorkerTarget: Sendable {
  var events: WorkerEventSource { get }
  func submit(_ effects: [AppEffect], trace: LatencyTrace?)
}

extension AppWorker: WorkerTarget {}

struct WorkerRouter {
  private static let initialFocusTimeout: UInt64 = 1_000_000_000
  private let registry: WorkerRegistry
  private var workers: [ProcessID: any WorkerTarget] = [:]
  private var initialFocusDeadline: UInt64 = .max
  private(set) var isRunning = false

  init(registry: WorkerRegistry) {
    self.registry = registry
  }

  private var adoptsSystemFocus: Bool {
    initialFocusDeadline != 0 && uptimeNanoseconds() < initialFocusDeadline
  }

  mutating func setRunning(_ running: Bool) {
    isRunning = running
    if running {
      if initialFocusDeadline == .max {
        initialFocusDeadline = uptimeNanoseconds() + Self.initialFocusTimeout
      }
    } else {
      workers.removeAll()
      initialFocusDeadline = .max
    }
  }

  mutating func attach(_ worker: any WorkerTarget) {
    workers[worker.events.pid] = worker
  }

  mutating func detach(_ source: WorkerEventSource) {
    if accepts(source) { workers[source.pid] = nil }
  }

  func accepts(_ source: WorkerEventSource) -> Bool {
    workers[source.pid]?.events === source
  }

  func contains(_ pid: ProcessID) -> Bool {
    workers[pid] != nil
  }

  func refresh(_ pid: ProcessID) {
    if let worker = workers[pid] {
      worker.submit([.snapshot], trace: nil)
    } else {
      DispatchQueue.main.async { [registry] in registry.adopt(pid) }
    }
  }

  mutating func noteFocusObserved() {
    initialFocusDeadline = 0
  }

  func deliver(_ effects: [ProcessID: [AppEffect]], trace: LatencyTrace?) {
    let focusRevisions = registry.focusRevisions
    var batches: [(any WorkerTarget, [AppEffect])] = []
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
        if registry.observesOnly {
          Diagnostics.runtime.debug("Would apply \(String(describing: effect), privacy: .public)")
        }
        submitted.append(effect)
      }
      if let worker, !submitted.isEmpty {
        batches.append((worker, submitted))
      }
    }
    if let trace, !batches.isEmpty {
      registry.latency.begin(trace, workers: batches.count)
    }
    for (worker, effects) in batches {
      worker.submit(effects, trace: trace)
    }
  }

  func releaseFocus(_ revision: Revision) {
    let focusRevisions = registry.focusRevisions
    focusRevisions.request(revision)
    guard !adoptsSystemFocus, !registry.observesOnly else {
      focusRevisions.markApplied(revision)
      return
    }
    registry.axQueue.async { [focusRevisions] in
      if !focusRevisions.isSuperseded(revision) {
        do throws(AXFailure) {
          try AX.activateOwnApplication { !focusRevisions.isSuperseded(revision) }
        } catch {
          Diagnostics.runtime.notice("Cannot release the focus: AX error \(error.code.rawValue)")
        }
      }
      focusRevisions.markApplied(revision)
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
