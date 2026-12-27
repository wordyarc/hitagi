import Foundation
import HitagiCore

actor EventLoop {
  enum Message: Sendable {
    case event(Event)
    case press(KeyPress)
    case attach(any WorkerTarget)
    case detach(WorkerEvents, then: @Sendable () -> Void)
    case observations(WorkerEvents, [Event])
    case windowList(known: Set<WindowID>, entries: [WindowListEntry])
    case checkWindows(force: Bool)
    case saveSession

    var changesBindings: Bool {
      switch self {
      case .event(.configLoaded), .event(.configFailed), .event(.secureInputChanged),
        .event(.sessionChanged), .event(.accessibilityChanged), .event(.hotkeyPressed):
        true
      case .event(.command(let request)):
        request.commands.contains {
          switch $0 {
          case .mode, .enable: true
          default: false
          }
        }
      default: false
      }
    }
  }

  private nonisolated let executor = RunLoopExecutor(name: "hitagi.model")
  private nonisolated let inbox: EventInbox
  private var state: CoreState

  private let latency: LatencyMonitor
  private let utility: DispatchSerialQueue
  private var router: WorkerRouter
  private let configWatcher: ConfigWatcher
  private let server: IPCServer
  private let snapshot: StateSnapshot
  private var persistence: SessionPersistence?
  private let hotkeys: HotkeyInput?
  private let windowList: WindowListSync
  private let presenter: Presenter?
  private let recorder: EventRecorder?
  private var presentation: Presentation?
  private var isRunning = false
  private var batchCount = 0
  private var nextTraceID: UInt64 = 1

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  init(
    inbox: EventInbox, latency: LatencyMonitor, utility: DispatchSerialQueue,
    pool: WorkerPool, configWatcher: ConfigWatcher, server: IPCServer, snapshot: StateSnapshot,
    persistence: SessionPersistence?, hotkeys: HotkeyInput?,
    presenter: Presenter?, recorder: EventRecorder?
  ) {
    self.inbox = inbox
    self.latency = latency
    self.utility = utility
    router = WorkerRouter(pool: pool)
    self.configWatcher = configWatcher
    self.server = server
    self.snapshot = snapshot
    self.persistence = persistence
    self.hotkeys = hotkeys
    windowList = WindowListSync(inbox: inbox, queue: utility)
    self.presenter = presenter
    self.recorder = recorder
    state = snapshot.current
  }

  private var sessionToSave: SavedSession? {
    guard router.isRunning, state.readiness.isSessionActive else { return nil }
    return state.savedSession
  }

  private var trackedWindows: Set<WindowID>? {
    isTrackingWindows ? Set(state.windows.keys) : nil
  }

  nonisolated func start() {
    executor.perform { [self] in
      assumeIsolated {
        $0.isRunning = true
        $0.windowList.start()
      }
    }
    inbox.setHandler { [weak self] in
      self?.executor.perform { [weak self] in
        self?.assumeIsolated { $0.drain() }
      }
    }
  }

  nonisolated func finish(then completion: @escaping @Sendable () -> Void = {}) {
    inbox.close()
    executor.perform { [self] in
      assumeIsolated { loop in
        loop.drain()
        loop.isRunning = false
        loop.process([.event(.terminationRequested)])
        loop.windowList.stop()
        let session = loop.sessionToSave
        loop.persistence?.close(saving: session)
        loop.router.setRunning(false)
      }
      completion()
    }
    executor.stop()
  }

  private var isTrackingWindows: Bool {
    isRunning && router.isRunning && state.readiness.isSessionActive
  }

  private var shownWindows: Set<WindowID> {
    Set(
      state.windows.values.filter {
        !$0.isMinimized && !$0.isNativeFullscreen && state.apps[$0.pid]?.isHidden != true
      }.map(\.id))
  }

  private func drain() {
    let messages = inbox.take()
    var first = messages.startIndex
    for index in messages.indices {
      guard case .press(let press) = messages[index] else { continue }
      Diagnostics.signposts.emitEvent("hotkey")
      latency.record(.hotkey, press.delay)
      latency.record(.model, since: press.received)
      let start = press.received - min(press.received, press.delay)
      let trace = LatencyTrace(id: nextTraceID, start: start)
      nextTraceID += 1
      process(messages[first...index], trace: trace)
      first = index + 1
    }
    if first < messages.endIndex { process(messages[first...]) }
  }

  private func process(_ messages: ArraySlice<Message>, trace: LatencyTrace? = nil) {
    var admitted: [Event] = []
    var removals: [WindowID: String] = [:]
    var strays: [WindowID: Rect] = [:]
    var bindingChanges = 0
    for message in messages {
      if message.changesBindings { bindingChanges += 1 }
      for event in events(for: message) where isAdmitted(event) {
        react(to: event)
        removals.merge(self.removals(by: event, from: message)) { first, _ in first }
        if case .windowStrayed(let id, _) = event {
          strays[id] = state.windows[id]?.frame
        }
        admitted.append(event)
      }
    }
    guard !admitted.isEmpty else { return }
    batchCount += 1
    let signposter = Diagnostics.signposts
    let interval = signposter.beginInterval(
      "reduce", id: signposter.makeSignpostID(), "\(admitted.count) events")
    let start = uptimeNanoseconds()
    let effects = reduce(&state, admitted)
    latency.record(.reduce, since: start)
    signposter.endInterval(
      "reduce", interval, "\(effects.count) effects, revision \(self.state.revision.rawValue)")
    log(removals)
    log(strays, returnedBy: effects)
    windowList.noteActivity(admitted)
    recorder?.record(batch: batchCount, events: admitted)
    snapshot.publish(state)
    if bindingChanges > 0 {
      let bindings = InputBindings(state)
      inbox.install(bindings, completing: bindingChanges)
      if isRunning {
        hotkeys?.configure(
          useTap: router.isRunning && !state.isSecureInputEnabled && !bindings.isEmpty)
      }
    }
    let routing = uptimeNanoseconds()
    perform(effects, trace: trace)
    latency.record(.route, since: routing)
    if let trace { latency.record(.submit, since: trace.start) }
    if isRunning {
      persistence?.scheduleSave(on: inbox)
      present(state.presentation)
    }
  }

  private func events(for message: Message) -> [Event] {
    switch message {
    case .event(let event):
      return [event]
    case .press(let press):
      return [.hotkeyPressed(press.hotkey)]
    case .attach(let worker):
      router.attach(worker)
      return []
    case .detach(let source, let stop):
      router.detach(source)
      stop()
      return []
    case .observations(let source, let events):
      return router.accepts(source) ? events : []
    case .saveSession:
      let session = sessionToSave
      persistence?.save(session)
      return []
    case .checkWindows(let force):
      windowList.request(force: force, knownWindows: trackedWindows)
      return []
    case .windowList(let known, let entries):
      guard isTrackingWindows else { return [] }
      let changes = windowList.changes(known: known, shown: shownWindows, entries: entries)
      for pid in changes.staleOwners {
        router.refresh(pid)
      }
      return changes.vanished.filter { state.windows[$0] != nil }.map(Event.windowDestroyed)
    }
  }

  private func removals(by event: Event, from message: Message) -> [WindowID: String] {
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
      router.contains(pid)
    case .windowCreated(let info), .windowReplaced(_, let info):
      router.contains(info.pid)
    default:
      true
    }
  }

  private func react(to event: Event) {
    windowList.note(event)
    switch event {
    case .focusObserved:
      router.noteFocusObserved()
    case .accessibilityChanged(let granted) where isRunning:
      router.setRunning(granted)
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
        router.releaseFocus(revision)
      case .registerHotkeys:
        break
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
    router.deliver(routed, trace: trace)
  }

  private func present(_ presentation: Presentation) {
    let previous = self.presentation
    guard presentation != previous else { return }
    self.presentation = presentation
    for change in previous.map(presentation.changes(since:)) ?? [] {
      server.broadcast(change)
    }
    presenter?.submit(presentation)
  }
}
