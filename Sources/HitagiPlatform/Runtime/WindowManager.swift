import AppKit
import Carbon.HIToolbox
import HitagiConfig
import HitagiCore
import HitagiIPC

@MainActor
public final class WindowManager {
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
  private static let terminationTimeout = 1.0

  public var onStatusChange: ((Status) -> Void)? {
    get { presenter.onStatusChange }
    set { presenter.onStatusChange = newValue }
  }

  private let options: Options
  private let inbox = EventInbox()
  private let snapshot = StateSnapshot(CoreState(config: .default))
  private let latency = LatencyRecorder()
  private let utility = DispatchSerialQueue(label: "hitagi.utility", qos: .userInitiated)
  private let shellQueue = DispatchSerialQueue(label: "hitagi.shell", qos: .userInitiated)
  private let axQueue = DispatchSerialQueue(label: "hitagi.ax", qos: .userInitiated)
  private let configWatcher: ConfigWatcher
  private let accessibility: AccessibilityWatcher
  private let registry: WorkerRegistry
  private let persistence: SessionPersistence?
  private let server: IPCServer
  private let system: SystemObserver
  private let carbonHotkeys: CarbonHotkeys?
  private let input: InputMonitor
  private let presenter: Presenter
  private let overlays: Overlays?
  private let loop: EventLoop
  private var lifecycle = Lifecycle.idle
  private var secureInputEnabled = false
  private var recovery: WindowRecovery.Helper?
  private var timers: [any DispatchSourceTimer] = []
  private var terminationHandler: (@MainActor () -> Void)?

  public init(options: Options = Options()) {
    self.options = options
    let environment = ProcessInfo.processInfo.environment
    let file = ConfigFile(
      url: (options.configURL ?? ConfigFile.defaultURL(environment: environment)).absoluteURL)
    configWatcher = ConfigWatcher(file: file, queue: utility) { [inbox] in inbox.post($0) }
    registry = WorkerRegistry(
      inbox: inbox, focusRevisions: FocusRevisions(), latency: latency, axQueue: axQueue,
      observesOnly: options.observesOnly)
    accessibility = AccessibilityWatcher { [registry] in registry.accessibilityChanged($0) }
    persistence =
      options.observesOnly ? nil : SessionPersistence(store: .standard(), queue: utility)
    server = IPCServer(
      path: IPC.socketPath(environment: environment), snapshot: snapshot, latency: latency,
      inbox: inbox, configFile: file)
    system = SystemObserver(inbox: inbox) { [registry] in registry.handle($0) }
    carbonHotkeys = options.observesOnly ? nil : CarbonHotkeys()
    input = InputMonitor(inbox: inbox, carbon: carbonHotkeys, latency: latency)
    overlays =
      if options.observesOnly {
        nil
      } else {
        Overlays { [inbox] in
          inbox.post(.command(CommandRequest(commands: [.focusWindow($0)])))
        }
      }
    presenter = Presenter(overlays: overlays, latency: latency)
    loop = EventLoop(
      inbox: inbox, latency: latency, utility: utility, shellQueue: shellQueue, registry: registry,
      configWatcher: configWatcher, server: server, snapshot: snapshot, persistence: persistence,
      input: options.observesOnly ? nil : input, presenter: presenter,
      recorder: Self.recorder(at: options.recordingURL))
  }

  public func start() {
    guard lifecycle == .idle else { return }
    lifecycle = .running
    if !options.observesOnly {
      recovery = WindowRecovery.startHelper()
    }
    overlays?.start()
    carbonHotkeys?.start { [weak self, inbox] hotkey, delay in
      inbox.press(hotkey, from: .carbon, delay: delay) {
        self?.carbonHotkeys?.register(inbox.carbonKeys)
      }
      self?.checkSecureInput()
    }
    system.start()
    input.startMouse { [system, weak input] enabled in
      system.setMouseFallback(enabled ? input : nil)
    }
    configWatcher.start()
    for app in NSWorkspace.shared.runningApplications where app.isManagedAtLaunch {
      inbox.post(.appLaunched(App(app)))
    }
    if let session = persistence?.load() {
      inbox.post(.sessionRestored(session))
    }
    let accessibility = accessibility
    axQueue.async {
      AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), AX.messagingTimeout)
      accessibility.check(prompting: true)
    }
    schedule(every: Self.accessibilityPollInterval, on: axQueue) { accessibility.check() }
    checkSecureInput()
    schedule(every: Self.secureInputPollInterval, on: .global(qos: .utility)) {
      [weak self, input] in
      input.checkTaps()
      DispatchQueue.main.async { [weak self] in self?.checkSecureInput() }
    }
    loop.start()
    server.start()
  }

  public func terminate(then completion: @escaping @MainActor () -> Void) {
    guard lifecycle == .running else {
      completion()
      return
    }
    lifecycle = .terminating
    terminationHandler = completion
    system.stop()
    server.stop()
    configWatcher.stop()
    carbonHotkeys?.stop()
    registry.prepareToClose()
    presenter.stop()
    for timer in timers {
      timer.cancel()
    }
    timers = []
    loop.finish { [weak self, utility, shellQueue, registry, input] in
      let group = DispatchGroup()
      group.enter()
      input.stop { group.leave() }
      for queue in [utility, shellQueue] {
        group.enter()
        queue.async { group.leave() }
      }
      DispatchQueue.main.async { [weak self] in
        group.enter()
        registry.close { group.leave() }
        group.notify(queue: .main) { [weak self] in self?.finishTermination() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.terminationTimeout) { [weak self] in
      MainActor.assumeIsolated { self?.finishTermination() }
    }
  }

  public func send(_ commands: [Command]) {
    inbox.post(.command(CommandRequest(commands: commands)))
  }

  public var monitorStatuses: [MonitorStatus] {
    snapshot.current.monitorStatuses
  }

  public var configEditor: URL {
    configWatcher.file.editor
  }

  public nonisolated func openConfig() async throws {
    let file = configWatcher.file
    try file.createIfMissing()
    _ = try await NSWorkspace.shared.open(
      [file.url], withApplicationAt: file.editor, configuration: NSWorkspace.OpenConfiguration())
  }

  private static func recorder(at url: URL?) -> EventRecorder? {
    guard let url else { return nil }
    do {
      return try EventRecorder(url: url)
    } catch {
      Diagnostics.runtime.error("Cannot record to \(url.path, privacy: .public): \(error)")
      return nil
    }
  }

  private func finishTermination() {
    guard let handler = terminationHandler else { return }
    terminationHandler = nil
    recovery?.process.terminate()
    handler()
  }

  private func checkSecureInput() {
    guard lifecycle == .running else { return }
    let isEnabled = IsSecureEventInputEnabled()
    guard isEnabled != secureInputEnabled else { return }
    secureInputEnabled = isEnabled
    inbox.post(.secureInputChanged(isEnabled: isEnabled))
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
