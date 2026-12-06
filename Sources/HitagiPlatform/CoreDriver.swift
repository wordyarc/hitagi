import AppKit
import Carbon.HIToolbox
import HitagiConfig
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

  private enum Lifecycle {
    case idle
    case running
    case terminating
  }

  private static let accessibilityPollInterval = 2.0
  private static let secureInputPollInterval = 2.0
  private static let windowListInterval = 5.0
  private static let windowListQuietPeriod = 0.25
  private static let terminationTimeout = 1.0

  public var onStatusChange: ((Status) -> Void)?

  private let options: Options
  private let mailbox = MainMailbox()
  private let focusRevisions = FocusRevisions()
  private let latency = LatencyMonitor()
  private let utility = DispatchSerialQueue(label: "hitagi.utility", qos: .utility)
  private let axQueue = DispatchSerialQueue(label: "hitagi.ax", qos: .userInitiated)
  private let configWatcher: ConfigWatcher
  private let snapshot: StateSnapshot
  private let accessibility: AccessibilityWatcher
  private let pool: WorkerPool
  private let persistence: SessionPersistence
  private var state = CoreState(config: .default)
  private var presentation: Presentation?
  private var lifecycle = Lifecycle.idle
  private var windowList = WindowListReconciler()
  private var windowListSchedule = WindowListSchedule()
  private var pendingWindowList: DispatchWorkItem?
  private var recovery: WindowRecovery.Helper?
  private var recorder: EventRecorder?
  private var system: SystemObserver?
  private var hotkeys: HotkeyCenter?
  private var server: IPCServer?
  private var overlays: Overlays?
  private var timers: [any DispatchSourceTimer] = []
  private var terminationHandler: (@MainActor () -> Void)?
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
    pool = WorkerPool(
      mailbox: mailbox, focusRevisions: focusRevisions, latency: latency, axQueue: axQueue,
      isReadOnly: options.observesOnly)
    persistence = SessionPersistence(store: .standard(), queue: utility)
  }

  public func start() {
    guard lifecycle == .idle else { return }
    lifecycle = .running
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
    let system = SystemObserver(mailbox: mailbox) { [pool] in pool.handle($0) }
    system.start()
    self.system = system

    mailbox.post(.monitorsChanged(Screens.monitors()))
    configWatcher.start()
    for app in NSWorkspace.shared.runningApplications where app.isManageable(eagerly: true) {
      mailbox.post(.appLaunched(App(app)))
    }
    if !options.observesOnly, let session = persistence.load() {
      mailbox.post(.sessionRestored(session))
    }

    let accessibility = accessibility
    axQueue.async {
      AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), AX.messagingTimeout)
      accessibility.check(prompting: true)
    }
    schedule(every: Self.accessibilityPollInterval, on: axQueue) { accessibility.check() }
    checkSecureInput()
    schedule(every: Self.secureInputPollInterval, on: .main) { [weak self] in
      MainActor.assumeIsolated { self?.checkSecureInput() }
    }
    schedule(every: Self.windowListInterval, on: .main) { [weak self] in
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
    guard lifecycle == .running else {
      completion()
      return
    }
    lifecycle = .terminating
    terminationHandler = completion
    hotkeys?.stop()
    system?.stop()
    server?.stop()
    configWatcher.stop()
    for timer in timers {
      timer.cancel()
    }
    timers = []
    pendingWindowList?.cancel()
    mailbox.post(.terminationRequested)
    drain()
    persistence.close(saving: sessionToSave)
    overlays?.stop()
    pool.close { [weak self] in self?.finishTermination() }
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

  public func focusWorkspace(_ name: WorkspaceName) {
    mailbox.post(.command(CommandRequest(commands: [.workspace(.name(name))])))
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
    pool.stop()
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
    guard isEnabled != state.isSecureInputEnabled else { return }
    mailbox.post(.secureInputChanged(isEnabled: isEnabled))
  }

  private func drain(trace: LatencyTrace? = nil) {
    let messages = mailbox.take()
    guard !messages.isEmpty else { return }
    let start = uptimeNanoseconds()
    batchCount += 1
    let signposter = Diagnostics.signposts
    let interval = signposter.beginInterval(
      "reduce", id: signposter.makeSignpostID(), "\(messages.count) messages")
    var admitted: [Event] = []
    for message in messages {
      admitted += events(for: message).filter(admit)
    }
    let effects = reduce(&state, admitted)
    if !admitted.isEmpty {
      windowListSchedule.noteActivity()
    }
    recorder?.record(batch: batchCount, events: admitted)
    snapshot.publish(state)
    persistence.scheduleSave { [weak self] in self?.sessionToSave }
    perform(effects, trace: trace)
    present(state.presentation)
    latency.record(.reduce, since: start)
    signposter.endInterval(
      "reduce", interval, "\(effects.count) effects, revision \(self.state.revision.rawValue)")
  }

  private var sessionToSave: SavedSession? {
    guard !options.observesOnly, pool.isRunning, state.readiness.isSessionActive else {
      return nil
    }
    return state.savedSession
  }

  private func present(_ presentation: Presentation) {
    let previous = self.presentation
    guard presentation != previous else { return }
    self.presentation = presentation
    if presentation.covers != previous?.covers {
      overlays?.show(presentation.covers)
    }
    if presentation.tabBars != previous?.tabBars {
      overlays?.show(presentation.tabBars)
    }
    if presentation.selection != previous?.selection {
      overlays?.show(presentation.selection)
    }
    for change in previous.map(presentation.changes(since:)) ?? [] {
      server?.broadcast(change)
    }
    if presentation.status != previous?.status {
      onStatusChange?(presentation.status)
    }
  }

  private func events(for message: DriverMessage) -> [Event] {
    switch message {
    case .event(let event):
      [event]
    case .windowList(let known, let entries):
      reconcileWindowList(known: known, entries: entries)
    }
  }

  private func admit(_ event: Event) -> Bool {
    switch event {
    case .appSnapshot(let pid, let infos):
      guard pool.contains(pid) else { return false }
      windowList.noteReported(infos.map(\.id))
    case .windowCreated(let info):
      guard pool.contains(info.pid) else { return false }
      windowList.noteReported([info.id])
      scheduleWindowList()
    case .windowDestroyed(let id):
      windowList.noteDestroyed(id)
      scheduleWindowList()
    case .focusObserved(let pid, _, _):
      guard pool.contains(pid) else { return false }
      pool.noteFocusObserved()
    case .appResponsivenessChanged(let pid, _):
      guard pool.contains(pid) else { return false }
    case .accessibilityChanged(true):
      if lifecycle == .running {
        pool.start()
      }
    case .accessibilityChanged(false):
      pool.stop()
      windowList.reset()
    case .sessionChanged(true):
      scheduleWindowList()
    default:
      break
    }
    return true
  }

  private func perform(_ effects: [Effect], trace: LatencyTrace?) {
    var routed: [ProcessID: [Effect]] = [:]
    for effect in effects {
      switch effect {
      case .place(_, let pid, _, _), .close(_, let pid), .requestSnapshot(let pid),
        .focus(_, let pid, _):
        routed[pid, default: []].append(effect)
      case .releaseFocus(let revision):
        pool.releaseFocus(revision)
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
      case .configReloaded(let errors):
        server?.broadcast(.configReloaded(errors: errors))
      }
    }
    pool.deliver(routed, trace: trace)
  }

  private func scheduleWindowList() {
    pendingWindowList?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.requestWindowList() }
    }
    pendingWindowList = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.windowListQuietPeriod, execute: work)
  }

  private func requestWindowListIfDue() {
    guard windowListSchedule.isDue(at: uptimeNanoseconds()) else { return }
    requestWindowList()
  }

  private func requestWindowList() {
    pendingWindowList = nil
    guard pool.isRunning, state.readiness.isSessionActive, lifecycle == .running else { return }
    windowListSchedule.noteRequest(at: uptimeNanoseconds())
    let known = Set(state.windows.keys)
    let mailbox = mailbox
    utility.async {
      mailbox.post(.windowList(known: known, entries: WindowList.entries()))
    }
  }

  private func reconcileWindowList(known: Set<WindowID>, entries: [WindowListEntry]) -> [Event] {
    guard state.readiness.isSessionActive, pool.isRunning else { return [] }
    let changes = windowList.reconcile(
      known: known, entries: entries, ownPID: ProcessID(rawValue: getpid()))
    for pid in changes.unknownOwners {
      pool.refresh(pid)
    }
    return changes.vanished.filter { state.windows[$0] != nil }.map(Event.windowDestroyed)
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
