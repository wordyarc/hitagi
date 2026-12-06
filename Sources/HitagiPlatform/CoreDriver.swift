import AppKit
import Carbon.HIToolbox
import HitagiCore
import HitagiIPC

@MainActor
public final class CoreDriver {
  public struct Options: Sendable {
    public var observesOnly: Bool
    public var recordingURL: URL?
    public var configURL: URL?

    public init(observesOnly: Bool = false, recordingURL: URL? = nil, configURL: URL? = nil) {
      self.observesOnly = observesOnly
      self.recordingURL = recordingURL
      self.configURL = configURL
    }
  }

  private static let accessibilityPollInterval = 2.0
  private static let secureInputPollInterval = 2.0
  private static let reconcileInterval = 5.0
  private static let reconcileQuietPeriod = 0.25
  private static let terminationTimeout = 1.0
  private static let initialFocusTimeout = 1.0
  private static let layoutSaveDelay = 1.0

  public var onStatusChange: ((Status) -> Void)?

  private let options: Options
  private let mailbox = MainMailbox()
  private let focusRevisions = FocusRevisions()
  private let latency = LatencyMonitor()
  private let utility = DispatchSerialQueue(label: "hitagi.utility", qos: .utility)
  private let configWatcher: ConfigWatcher
  private let snapshot: StateSnapshot
  private let accessibility: AccessibilityWatcher
  private let layoutStore = LayoutStore.standard()
  private var recovery: WindowRecovery.Helper?
  private var savedLayout: SavedLayout?
  private var state = CoreState()
  private var publishedStatus: Status?
  private var recorder: EventRecorder?
  private var system: SystemObserver?
  private var hotkeys: HotkeyCenter?
  private var server: IPCServer?
  private var overlays: Overlays?
  private var timers: [any DispatchSourceTimer] = []
  private var workers: [ProcessID: AppWorker] = [:]
  private var seenWindows: Set<WindowID> = []
  private var pendingReconcile: DispatchWorkItem?
  private var isLayoutSaveScheduled = false
  private var windowListSchedule = WindowListSchedule()
  private var terminationHandler: (@MainActor () -> Void)?
  private var hasAccessibility = false
  private var isSecureInputEnabled = false
  private var adoptsSystemFocus = true
  private var isStarted = false
  private var isTerminating = false
  private var batchCount = 0
  private var nextTraceID: UInt64 = 1

  public init(options: Options = Options()) {
    self.options = options
    let file = ConfigFile(
      url: (options.configURL
        ?? ConfigFile.defaultURL(environment: ProcessInfo.processInfo.environment)).absoluteURL)
    configWatcher = ConfigWatcher(file: file, queue: utility) { [mailbox] in mailbox.post($0) }
    snapshot = StateSnapshot(state)
    accessibility = AccessibilityWatcher(mailbox: mailbox)
  }

  public func start() {
    guard !isStarted else { return }
    isStarted = true
    mailbox.setHandler { [weak self] in self?.drain() }
    if !options.observesOnly {
      recovery = WindowRecovery.startHelper()
      let overlays = Overlays { [weak self] in self?.focusWindow($0) }
      overlays.start()
      self.overlays = overlays
    }
    if let url = options.recordingURL {
      do {
        recorder = try EventRecorder(url: url)
      } catch {
        Diagnostics.driver.error("Cannot record to \(url.path, privacy: .public): \(error)")
      }
    }
    hotkeys = HotkeyCenter { [weak self] in self?.press($0, delay: $1) }
    let system = SystemObserver { [weak self] in self?.handle($0) }
    system.start()
    self.system = system

    mailbox.post(.monitorsChanged(Screens.monitors()))
    configWatcher.start()
    for app in NSWorkspace.shared.runningApplications where isEligible(app, eagerly: true) {
      mailbox.post(.appLaunched(App(app)))
    }
    if !options.observesOnly, let layout = layoutStore.load() {
      mailbox.post(.layoutRestored(layout))
    }

    let accessibility = accessibility
    utility.async {
      AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), AX.messagingTimeout)
      accessibility.check(prompting: true)
    }
    schedule(every: Self.accessibilityPollInterval, on: utility) { accessibility.check() }
    checkSecureInput()
    schedule(every: Self.secureInputPollInterval, on: .main) { [weak self] in
      MainActor.assumeIsolated { self?.checkSecureInput() }
    }
    schedule(every: Self.reconcileInterval, on: .main) { [weak self] in
      MainActor.assumeIsolated { self?.requestWindowListIfDue() }
    }

    let server = IPCServer(
      path: IPC.socketPath(environment: ProcessInfo.processInfo.environment),
      snapshot: snapshot,
      latency: latency,
      mailbox: mailbox,
      configFile: configWatcher.file
    )
    server.start()
    self.server = server
  }

  public func terminate(then completion: @escaping @MainActor () -> Void) {
    guard isStarted, !isTerminating else {
      completion()
      return
    }
    isTerminating = true
    terminationHandler = completion
    hotkeys?.stop()
    system?.stop()
    server?.stop()
    configWatcher.stop()
    for timer in timers {
      timer.cancel()
    }
    timers = []
    pendingReconcile?.cancel()
    mailbox.post(.terminationRequested)
    drain()
    saveLayout()
    overlays?.stop()

    let group = DispatchGroup()
    for worker in workers.values {
      group.enter()
      worker.barrier { group.leave() }
    }
    group.notify(queue: .main) { [weak self] in
      MainActor.assumeIsolated { self?.finishTermination() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.terminationTimeout) { [weak self] in
      MainActor.assumeIsolated { self?.finishTermination() }
    }
  }

  public func reloadConfig() {
    mailbox.post(.command(CommandRequest(commands: [.reloadConfig])))
  }

  public func setEnabled(_ isEnabled: Bool) {
    mailbox.post(.command(CommandRequest(commands: [.enable(isEnabled ? .on : .off)])))
  }

  public func focusWorkspace(_ name: String) {
    mailbox.post(
      .command(
        CommandRequest(commands: [
          .workspace(.name(name), wrapsAround: false, autoBackAndForth: false)
        ])))
  }

  public var configEditor: URL {
    configWatcher.file.editor
  }

  public var monitorStatuses: [MonitorStatus] {
    state.monitorStatuses
  }

  public nonisolated func openConfig() async throws {
    let file = configWatcher.file
    try file.createIfMissing()
    _ = try await NSWorkspace.shared.open(
      [file.url], withApplicationAt: file.editor, configuration: NSWorkspace.OpenConfiguration())
  }

  private func finishTermination() {
    guard let handler = terminationHandler else { return }
    terminationHandler = nil
    for worker in workers.values {
      worker.stop()
    }
    workers = [:]
    utility.sync {}
    recovery?.process.terminate()
    handler()
  }

  private func focusWindow(_ id: WindowID) {
    mailbox.post(.command(CommandRequest(commands: [.focusWindow(id)])))
  }

  private func press(_ hotkey: Hotkey, delay: UInt64) {
    Diagnostics.signposts.emitEvent("hotkey")
    let now = uptimeNanoseconds()
    latency.record(.hotkey, delay)
    let trace = LatencyTrace(id: nextTraceID, start: now - min(delay, now))
    nextTraceID += 1
    mailbox.post(.hotkeyPressed(hotkey))
    drain(trace: trace)
  }

  private func checkSecureInput() {
    let isEnabled = IsSecureEventInputEnabled()
    guard isEnabled != isSecureInputEnabled else { return }
    isSecureInputEnabled = isEnabled
    mailbox.post(.secureInputChanged(isEnabled: isEnabled))
  }

  private func handle(_ signal: SystemSignal) {
    switch signal {
    case .appLaunched(let app):
      guard isEligible(app, eagerly: true) else { return }
      mailbox.post(.appLaunched(App(app)))
      if hasAccessibility {
        startWorker(for: app)
      }
    case .appTerminated(let pid):
      workers.removeValue(forKey: pid)?.stop()
      mailbox.post(.appTerminated(pid))
    case .appActivated(let pid):
      if workers[pid] == nil, hasAccessibility,
        let app = NSRunningApplication(processIdentifier: pid.rawValue),
        isEligible(app, eagerly: false)
      {
        mailbox.post(.appLaunched(App(app)))
        startWorker(for: app)
      }
      workers[pid]?.reportActivation(stamp: focusRevisions.lastApplied)
    case .appHiddenChanged(let pid, let isHidden):
      mailbox.post(.appHiddenChanged(pid, isHidden: isHidden))
    case .monitorsChanged(let monitors):
      mailbox.post(.monitorsChanged(monitors))
    case .sessionChanged(let isActive):
      mailbox.post(.sessionChanged(isActive: isActive))
    case .mouseButtonChanged(let isPressed, let location):
      mailbox.post(.mouseButtonChanged(isPressed: isPressed, location: location))
    }
  }

  private func drain(trace: LatencyTrace? = nil) {
    let messages = mailbox.take()
    guard !messages.isEmpty else { return }
    let start = uptimeNanoseconds()
    batchCount += 1
    let signposter = Diagnostics.signposts
    let interval = signposter.beginInterval(
      "reduce", id: signposter.makeSignpostID(), "\(messages.count) messages")
    var effects: [Effect] = []
    var admitted: [Event] = []
    for message in DriverMessage.deferringFocusObservations(messages) {
      for event in events(for: message) where admit(event) {
        admitted.append(event)
        effects += reduce(&state, event)
      }
    }
    effects = coalesce(effects)
    if !admitted.isEmpty {
      windowListSchedule.noteActivity()
    }
    recorder?.record(batch: batchCount, events: admitted)
    snapshot.publish(state)
    scheduleLayoutSave()
    perform(effects, trace: trace)
    latency.record(.reduce, since: start)
    signposter.endInterval(
      "reduce", interval, "\(effects.count) effects, revision \(self.state.revision.rawValue)")
    publishStatus()
  }

  private func scheduleLayoutSave() {
    guard !isLayoutSaveScheduled, !isTerminating else { return }
    isLayoutSaveScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.layoutSaveDelay) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.isTerminating else { return }
        self.isLayoutSaveScheduled = false
        self.saveLayout()
      }
    }
  }

  private func saveLayout() {
    guard !options.observesOnly, hasAccessibility, state.isSessionActive,
      let layout = state.savedLayout, layout != savedLayout
    else { return }
    savedLayout = layout
    utility.async { [layoutStore] in layoutStore.save(layout) }
  }

  private func publishStatus() {
    let status = state.status
    guard status != publishedStatus else { return }
    publishedStatus = status
    onStatusChange?(status)
  }

  private func events(for message: DriverMessage) -> [Event] {
    switch message {
    case .event(let event):
      [event]
    case .windowList(let known, let entries):
      reconcile(known: known, entries: entries)
    }
  }

  private func admit(_ event: Event) -> Bool {
    switch event {
    case .appSnapshot(let pid, let infos):
      guard workers[pid] != nil else { return false }
      seenWindows.formUnion(infos.map(\.id))
    case .windowCreated(let info):
      guard workers[info.pid] != nil else { return false }
      seenWindows.insert(info.id)
      scheduleReconcile()
    case .windowDestroyed(let id):
      seenWindows.remove(id)
      scheduleReconcile()
    case .focusObserved(let pid, _, _):
      guard workers[pid] != nil else { return false }
      adoptsSystemFocus = false
    case .appResponsivenessChanged(let pid, _):
      guard workers[pid] != nil else { return false }
    case .accessibilityChanged(let isGranted):
      guard isGranted != hasAccessibility else { break }
      hasAccessibility = isGranted
      if isGranted {
        startWorkers()
      } else {
        stopWorkers()
      }
    case .sessionChanged(true):
      scheduleReconcile()
    default:
      break
    }
    return true
  }

  private func perform(_ effects: [Effect], trace: LatencyTrace?) {
    var routed: [ProcessID: [Effect]] = [:]
    var covers: [ParkingCover]?
    var tabBars: [TabBar]?
    var selection: SelectionOutline??
    for effect in effects {
      switch effect {
      case .place(_, let pid, _, _), .close(_, let pid), .requestSnapshot(let pid):
        routed[pid, default: []].append(effect)
      case .coverParkedWindows(let list):
        covers = list
      case .showTabBars(let bars):
        tabBars = bars
      case .outlineSelection(let outline):
        selection = .some(outline)
      case .focus(_, let pid, let revision):
        focusRevisions.request(revision)
        if adoptsSystemFocus {
          focusRevisions.markApplied(revision)
        } else {
          routed[pid, default: []].append(effect)
        }
      case .releaseFocus(let revision):
        focusRevisions.request(revision)
        if adoptsSystemFocus || options.observesOnly {
          focusRevisions.markApplied(revision)
        } else {
          utility.async { [focusRevisions] in
            if !focusRevisions.isSuperseded(revision) {
              do throws(AXFailure) {
                try AX.activateOwnApplication()
              } catch {
                Diagnostics.driver.notice(
                  "Cannot release the focus: AX error \(error.code.rawValue)")
              }
            }
            focusRevisions.markApplied(revision)
          }
        }
      case .registerHotkeys(let list):
        if !options.observesOnly {
          hotkeys?.register(list)
        }
      case .hotkeyFailed(let hotkey, let message):
        Diagnostics.hotkeys.info(
          "\(hotkey.description, privacy: .public): \(message, privacy: .public)")
      case .spawn(let script):
        utility.async { Shell.spawn(script) }
      case .reloadConfig:
        configWatcher.reload()
      case .reply(let id, let result):
        server?.reply(id, result)
      case .broadcast(let change):
        server?.broadcast(change)
      }
    }
    let recipients = routed.keys.filter { workers[$0] != nil }.count
    if let trace, recipients > 0 {
      latency.begin(trace, workers: recipients)
    }
    for (pid, effects) in routed.sorted(by: { $0.key < $1.key }) {
      if options.observesOnly {
        for effect in effects {
          Diagnostics.driver.debug("Would apply \(String(describing: effect), privacy: .public)")
        }
      }
      if let worker = workers[pid] {
        worker.submit(effects, trace: trace)
      } else {
        for case .focus(_, _, let revision) in effects {
          focusRevisions.markApplied(revision)
        }
      }
    }
    if let covers {
      overlays?.show(covers)
    }
    if let tabBars {
      overlays?.show(tabBars)
    }
    if let selection {
      overlays?.show(selection)
    }
  }

  private func startWorkers() {
    for app in NSWorkspace.shared.runningApplications where isEligible(app, eagerly: true) {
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

  private func stopWorkers() {
    for worker in workers.values {
      worker.stop()
    }
    workers = [:]
    seenWindows = []
  }

  private func startWorker(for app: NSRunningApplication) {
    let pid = ProcessID(rawValue: app.processIdentifier)
    guard workers[pid] == nil, !app.isTerminated, !isTerminating else { return }
    let worker = AppWorker(
      application: app,
      events: mailbox,
      focusRevisions: focusRevisions,
      latency: latency,
      isReadOnly: options.observesOnly
    )
    workers[pid] = worker
    worker.start()
  }

  private func isEligible(_ app: NSRunningApplication, eagerly: Bool) -> Bool {
    guard app.processIdentifier > 0, app.processIdentifier != getpid(), !app.isTerminated else {
      return false
    }
    switch app.activationPolicy {
    case .regular: return true
    case .accessory: return !eagerly
    default: return false
    }
  }

  private func scheduleReconcile() {
    pendingReconcile?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.requestWindowList() }
    }
    pendingReconcile = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconcileQuietPeriod, execute: work)
  }

  private func requestWindowListIfDue() {
    guard windowListSchedule.isDue(at: uptimeNanoseconds()) else { return }
    requestWindowList()
  }

  private func requestWindowList() {
    pendingReconcile = nil
    guard hasAccessibility, state.isSessionActive, !isTerminating else { return }
    windowListSchedule.noteRequest(at: uptimeNanoseconds())
    let known = Set(state.windows.keys)
    let mailbox = mailbox
    utility.async {
      mailbox.post(.windowList(known: known, entries: WindowList.entries()))
    }
  }

  private func reconcile(known: Set<WindowID>, entries: [WindowListEntry]) -> [Event] {
    guard state.isSessionActive, hasAccessibility else { return [] }
    let present = Set(entries.map(\.id))
    let destroyed = known.subtracting(present).sorted().filter { state.windows[$0] != nil }
    var unknownOwners: Set<ProcessID> = []
    for entry in entries
    where entry.layer == 0 && entry.isOnScreen && entry.pid.rawValue != getpid()
      && seenWindows.insert(entry.id).inserted
    {
      unknownOwners.insert(entry.pid)
    }
    for pid in unknownOwners.sorted() {
      if let worker = workers[pid] {
        worker.submit([.requestSnapshot(pid)])
      } else if let app = NSRunningApplication(processIdentifier: pid.rawValue),
        isEligible(app, eagerly: false)
      {
        mailbox.post(.appLaunched(App(app)))
        startWorker(for: app)
      }
    }
    return destroyed.map(Event.windowDestroyed)
  }

  private func schedule(
    every interval: Double, on queue: DispatchQueue, _ handler: @escaping @Sendable () -> Void
  ) {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(250))
    timer.setEventHandler(handler: handler)
    timer.resume()
    timers.append(timer)
  }
}

extension App {
  fileprivate init(_ app: NSRunningApplication) {
    self.init(
      pid: ProcessID(rawValue: app.processIdentifier),
      bundleID: app.bundleIdentifier,
      name: app.localizedName ?? "",
      isHidden: app.isHidden
    )
  }
}
