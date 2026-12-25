import Foundation
import HitagiCore

@MainActor
final class EventLoop {
  var onStatusChange: ((Status) -> Void)?
  private(set) var state: CoreState

  private let mailbox: MainMailbox
  private let latency: LatencyMonitor
  private let utility: DispatchSerialQueue
  private let pool: WorkerPool
  private let configWatcher: ConfigWatcher
  private let server: IPCServer
  private let snapshot: StateSnapshot
  private let persistence: SessionPersistence?
  private let hotkeys: HotkeyCenter?
  private let windowList: WindowListSync
  private let overlays: Overlays?
  private let recorder: EventRecorder?
  private var presentation: Presentation?
  private var isRunning = false
  private var batchCount = 0
  private var nextTraceID: UInt64 = 1

  init(
    mailbox: MainMailbox, latency: LatencyMonitor, utility: DispatchSerialQueue,
    pool: WorkerPool, configWatcher: ConfigWatcher, server: IPCServer, snapshot: StateSnapshot,
    persistence: SessionPersistence?, hotkeys: HotkeyCenter?, windowList: WindowListSync,
    overlays: Overlays?, recorder: EventRecorder?
  ) {
    self.mailbox = mailbox
    self.latency = latency
    self.utility = utility
    self.pool = pool
    self.configWatcher = configWatcher
    self.server = server
    self.snapshot = snapshot
    self.persistence = persistence
    self.hotkeys = hotkeys
    self.windowList = windowList
    self.overlays = overlays
    self.recorder = recorder
    state = snapshot.current
  }

  var sessionToSave: SavedSession? {
    guard pool.isRunning, state.readiness.isSessionActive else { return nil }
    return state.savedSession
  }

  var trackedWindows: Set<WindowID>? {
    isTrackingWindows ? Set(state.windows.keys) : nil
  }

  func start() {
    guard !isRunning else { return }
    isRunning = true
    mailbox.setHandler { [weak self] in self?.drain() }
  }

  func finish() {
    guard isRunning else { return }
    isRunning = false
    mailbox.post(.terminationRequested)
    drain()
  }

  private var isTrackingWindows: Bool {
    isRunning && pool.isRunning && state.readiness.isSessionActive
  }

  private var shownWindows: Set<WindowID> {
    Set(
      state.windows.values.filter {
        !$0.isMinimized && !$0.isNativeFullscreen && state.apps[$0.pid]?.isHidden != true
      }.map(\.id))
  }

  func press(_ hotkey: Hotkey, delay: UInt64) {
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
    var removals: [WindowID: String] = [:]
    var strays: [WindowID: Rect] = [:]
    for message in messages {
      for event in events(for: message) where isAdmitted(event) {
        react(to: event)
        removals.merge(self.removals(by: event, from: message)) { first, _ in first }
        if case .windowStrayed(let id, _) = event {
          strays[id] = state.windows[id]?.frame
        }
        admitted.append(event)
      }
    }
    let effects = reduce(&state, admitted)
    log(removals)
    log(strays, returnedBy: effects)
    if !admitted.isEmpty {
      windowList.noteActivity()
    }
    recorder?.record(batch: batchCount, events: admitted)
    snapshot.publish(state)
    persistence?.scheduleSave { [weak self] in self?.sessionToSave }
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
      guard isTrackingWindows else { return [] }
      let changes = windowList.changes(known: known, shown: shownWindows, entries: entries)
      for pid in changes.staleOwners {
        pool.refresh(pid)
      }
      return changes.vanished.filter { state.windows[$0] != nil }.map(Event.windowDestroyed)
    }
  }

  private func removals(by event: Event, from message: DriverMessage) -> [WindowID: String] {
    let windows: [WindowID]
    let reason: String
    switch event {
    case .windowDestroyed(let id):
      windows = [id]
      if case .windowList = message {
        reason = "missing from the window list"
      } else {
        reason = "reported destroyed"
      }
    case .appSnapshot(let pid, let infos, let unreadable):
      let present = Set(infos.map(\.id)).union(unreadable)
      windows = state.windows.values.filter { $0.pid == pid && !present.contains($0.id) }.map(\.id)
      reason = "missing from the app snapshot"
    case .appTerminated(let pid):
      windows = state.windows.values.filter { $0.pid == pid }.map(\.id)
      reason = "app terminated"
    default:
      return [:]
    }
    return Dictionary(uniqueKeysWithValues: windows.map { ($0, reason) })
      .filter { state.windows[$0.key] != nil }
  }

  private func log(_ removals: [WindowID: String]) {
    for (id, reason) in removals.sorted(by: { $0.key < $1.key }) where state.windows[id] == nil {
      Diagnostics.driver.notice(
        "Removed window \(id.rawValue): \(reason, privacy: .public)")
    }
  }

  private func log(_ strays: [WindowID: Rect], returnedBy effects: [Effect]) {
    guard !strays.isEmpty else { return }
    for case .app(_, .place(let id, _, _)) in effects {
      guard let frame = strays[id] else { continue }
      Diagnostics.driver.notice(
        "Returned window \(id.rawValue) from \(frame.x), \(frame.y), \(frame.width)×\(frame.height)"
      )
    }
  }

  private func isAdmitted(_ event: Event) -> Bool {
    switch event {
    case .appSnapshot(let pid, _, _), .focusObserved(let pid, _, _, _),
      .appResponsivenessChanged(let pid, _):
      pool.contains(pid)
    case .windowCreated(let info), .windowReplaced(_, let info):
      pool.contains(info.pid)
    default:
      true
    }
  }

  private func react(to event: Event) {
    windowList.note(event)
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
        hotkeys?.register(list)
      case .hotkeyFailed(let hotkey, let error):
        Diagnostics.hotkeys.info(
          "\(hotkey.description, privacy: .public): \(error.description, privacy: .public)")
      case .spawn(let script):
        utility.async { Shell.spawn(script) }
      case .reloadConfig:
        configWatcher.reload()
      case .configReloaded(let errors):
        server.broadcast(.configReloaded(errors: errors))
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
