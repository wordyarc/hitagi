import Foundation
import HitagiConfig
import HitagiCore

@MainActor
final class EventLoop {
  var onStatusChange: ((Status) -> Void)?
  private(set) var state: CoreState

  private let options: CoreDriver.Options
  private let mailbox: MainMailbox
  private let latency: LatencyMonitor
  private let utility: DispatchSerialQueue
  private let pool: WorkerPool
  private let configWatcher: ConfigWatcher
  private let server: IPCServer
  private let snapshot: StateSnapshot
  private let persistence: SessionPersistence
  private var hotkeys: HotkeyCenter?
  private var windowList: WindowListSync?
  private var overlays: Overlays?
  private var recorder: EventRecorder?
  private var presentation: Presentation?
  private var isRunning = false
  private var batchCount = 0
  private var nextTraceID: UInt64 = 1

  init(
    options: CoreDriver.Options, mailbox: MainMailbox, latency: LatencyMonitor,
    utility: DispatchSerialQueue, pool: WorkerPool, configWatcher: ConfigWatcher,
    server: IPCServer, snapshot: StateSnapshot, persistence: SessionPersistence
  ) {
    self.options = options
    self.mailbox = mailbox
    self.latency = latency
    self.utility = utility
    self.pool = pool
    self.configWatcher = configWatcher
    self.server = server
    self.snapshot = snapshot
    self.persistence = persistence
    state = snapshot.current
  }

  func start() {
    guard !isRunning else { return }
    isRunning = true
    if let url = options.recordingURL {
      do {
        recorder = try EventRecorder(url: url)
      } catch {
        Diagnostics.driver.error("Cannot record to \(url.path, privacy: .public): \(error)")
      }
    }
    if !options.observesOnly {
      let overlays = Overlays { [mailbox] in
        mailbox.post(.command(CommandRequest(commands: [.focusWindow($0)])))
      }
      overlays.start()
      self.overlays = overlays
    }
    hotkeys = HotkeyCenter { [weak self] in self?.press($0, delay: $1) }
    let windowList = WindowListSync(mailbox: mailbox, queue: utility) { [weak self] in
      guard let self, isTrackingWindows else { return nil }
      return Set(state.windows.keys)
    }
    windowList.start()
    self.windowList = windowList
    mailbox.setHandler { [weak self] in self?.drain() }
  }

  func finish() {
    guard isRunning else { return }
    isRunning = false
    hotkeys?.stop()
    windowList?.stop()
    mailbox.post(.terminationRequested)
    drain()
    persistence.close(saving: sessionToSave)
    overlays?.stop()
  }

  private var isTrackingWindows: Bool {
    isRunning && pool.isRunning && state.readiness.isSessionActive
  }

  private var sessionToSave: SavedSession? {
    guard !options.observesOnly, pool.isRunning, state.readiness.isSessionActive else {
      return nil
    }
    return state.savedSession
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
      for event in events(for: message) where isAdmitted(event) {
        react(to: event)
        admitted.append(event)
      }
    }
    let effects = reduce(&state, admitted)
    if !admitted.isEmpty {
      windowList?.noteActivity()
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

  private func events(for message: DriverMessage) -> [Event] {
    switch message {
    case .event(let event):
      return [event]
    case .windowList(let known, let entries):
      guard let windowList, isTrackingWindows else { return [] }
      let changes = windowList.changes(known: known, entries: entries)
      for pid in changes.unknownOwners {
        pool.refresh(pid)
      }
      return changes.vanished.filter { state.windows[$0] != nil }.map(Event.windowDestroyed)
    }
  }

  private func isAdmitted(_ event: Event) -> Bool {
    switch event {
    case .appSnapshot(let pid, _), .focusObserved(let pid, _, _),
      .appResponsivenessChanged(let pid, _):
      pool.contains(pid)
    case .windowCreated(let info):
      pool.contains(info.pid)
    default:
      true
    }
  }

  private func react(to event: Event) {
    windowList?.note(event)
    switch event {
    case .focusObserved:
      pool.noteFocusObserved()
    case .accessibilityChanged(isGranted: true) where isRunning:
      pool.start()
    case .accessibilityChanged(isGranted: false):
      pool.stop()
    default:
      break
    }
  }

  private func perform(_ effects: [Effect], trace: LatencyTrace?) {
    var routed: [ProcessID: [AppEffect]] = [:]
    for effect in effects {
      switch effect {
      case .app(let pid, let effect):
        routed[pid, default: []].append(effect)
      case .releaseFocus(let revision):
        pool.releaseFocus(revision)
      case .registerHotkeys(let list):
        if !options.observesOnly {
          hotkeys?.register(list)
        }
      case .hotkeyFailed(let hotkey, let error):
        Diagnostics.hotkeys.info(
          "\(hotkey.description, privacy: .public): \(error.description, privacy: .public)")
      case .spawn(let script):
        utility.async { Shell.spawn(script) }
      case .reloadConfig:
        configWatcher.reload()
      case .reply(let id, let result):
        server.reply(id, result)
      }
    }
    pool.deliver(routed, trace: trace)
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
      server.broadcast(change)
    }
    if presentation.status != previous?.status {
      onStatusChange?(presentation.status)
    }
  }
}
