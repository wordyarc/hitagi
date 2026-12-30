import AppKit
import HitagiCore

enum AppChange {
  case launched(NSRunningApplication)
  case terminated(ProcessID)
  case activated(ProcessID)
}

@MainActor
final class SystemObserver: NSObject {
  private enum Suspension: Hashable {
    case systemAsleep
    case displaysAsleep
    case screenLocked
    case sessionInactive
  }

  private static let screenSettleDelay = 0.3
  private static let maximumScreenSettleTime = 1.0

  private let inbox: EventInbox
  private let onAppChange: (AppChange) -> Void
  private var suspensions: Set<Suspension> = []
  private var pendingScreenChange: DispatchWorkItem?
  private var screenChangeDeadline: DispatchTime?
  private var reportedScreens: [MonitorID: Rect] = [:]
  private var mouseMonitor: Any?
  private var isRunning = false

  init(inbox: EventInbox, onAppChange: @escaping (AppChange) -> Void) {
    self.inbox = inbox
    self.onAppChange = onAppChange
  }

  func start() {
    isRunning = true
    let workspace = NSWorkspace.shared.notificationCenter
    let observations: [(Selector, Notification.Name)] = [
      (#selector(applicationLaunched), NSWorkspace.didLaunchApplicationNotification),
      (#selector(applicationTerminated), NSWorkspace.didTerminateApplicationNotification),
      (#selector(applicationActivated), NSWorkspace.didActivateApplicationNotification),
      (#selector(applicationHidden), NSWorkspace.didHideApplicationNotification),
      (#selector(applicationUnhidden), NSWorkspace.didUnhideApplicationNotification),
      (#selector(systemWillSleep), NSWorkspace.willSleepNotification),
      (#selector(systemDidWake), NSWorkspace.didWakeNotification),
      (#selector(displaysDidSleep), NSWorkspace.screensDidSleepNotification),
      (#selector(displaysDidWake), NSWorkspace.screensDidWakeNotification),
      (#selector(sessionDidResignActive), NSWorkspace.sessionDidResignActiveNotification),
      (#selector(sessionDidBecomeActive), NSWorkspace.sessionDidBecomeActiveNotification),
    ]
    for (selector, name) in observations {
      workspace.addObserver(self, selector: selector, name: name, object: nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(screenParametersChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    let distributed = DistributedNotificationCenter.default()
    distributed.addObserver(
      self, selector: #selector(screenLocked),
      name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    distributed.addObserver(
      self, selector: #selector(screenUnlocked),
      name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    reportMonitors()
  }

  func setMouseFallback(_ input: InputMonitor?) {
    if let mouseMonitor {
      NSEvent.removeMonitor(mouseMonitor)
      self.mouseMonitor = nil
    }
    guard isRunning, let input else { return }
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
      [weak input] event in
      let location = event.cgEvent.map { Point($0.location) } ?? Screens.mouseLocation()
      input?.mouseFromAppKit(isPressed: event.type == .leftMouseDown, location: location)
    }
  }

  func stop() {
    isRunning = false
    setMouseFallback(nil)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    NotificationCenter.default.removeObserver(self)
    DistributedNotificationCenter.default().removeObserver(self)
    pendingScreenChange?.cancel()
  }

  private func scheduleMonitorRefresh() {
    pendingScreenChange?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.reportMonitors() }
    }
    pendingScreenChange = work
    let now = DispatchTime.now()
    let deadline = screenChangeDeadline ?? now + Self.maximumScreenSettleTime
    screenChangeDeadline = deadline
    DispatchQueue.main.asyncAfter(
      deadline: min(now + Self.screenSettleDelay, deadline), execute: work)
  }

  private func reportMonitors() {
    pendingScreenChange = nil
    screenChangeDeadline = nil
    let monitors = Screens.monitors()
    reportedScreens = Self.screens(of: monitors)
    inbox.post(.monitorsChanged(monitors))
  }

  private static func screens(of monitors: [Monitor]) -> [MonitorID: Rect] {
    Dictionary(monitors.map { ($0.id, $0.frame) }) { first, _ in first }
  }

  @objc private func applicationLaunched(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    onAppChange(.launched(app))
  }

  @objc private func applicationTerminated(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    onAppChange(.terminated(ProcessID(rawValue: app.processIdentifier)))
  }

  @objc private func applicationActivated(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    onAppChange(.activated(ProcessID(rawValue: app.processIdentifier)))
  }

  @objc private func applicationHidden(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    inbox.post(.appHiddenChanged(ProcessID(rawValue: app.processIdentifier), isHidden: true))
  }

  @objc private func applicationUnhidden(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    inbox.post(.appHiddenChanged(ProcessID(rawValue: app.processIdentifier), isHidden: false))
  }

  @objc private func systemWillSleep() { set(.systemAsleep, true) }
  @objc private func systemDidWake() { set(.systemAsleep, false) }
  @objc private func displaysDidSleep() { set(.displaysAsleep, true) }
  @objc private func displaysDidWake() { set(.displaysAsleep, false) }
  @objc private func screenLocked() { set(.screenLocked, true) }
  @objc private func screenUnlocked() { set(.screenLocked, false) }
  @objc private func sessionDidResignActive() { set(.sessionInactive, true) }
  @objc private func sessionDidBecomeActive() { set(.sessionInactive, false) }

  @objc private func screenParametersChanged() {
    if Self.screens(of: Screens.monitors()) != reportedScreens {
      inbox.post(.monitorsChanging)
    }
    scheduleMonitorRefresh()
  }

  private func set(_ suspension: Suspension, _ isActive: Bool) {
    let wasActive = suspensions.isEmpty
    if isActive {
      suspensions.insert(suspension)
    } else {
      suspensions.remove(suspension)
    }
    guard wasActive != suspensions.isEmpty else { return }
    let resumes = suspensions.isEmpty
    if resumes {
      inbox.post(.monitorsChanging)
    }
    inbox.post(.sessionChanged(isActive: resumes))
    if resumes {
      scheduleMonitorRefresh()
    }
  }

  private func application(in notification: Notification) -> NSRunningApplication? {
    notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
  }
}
