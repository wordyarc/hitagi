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

  private let mailbox: EventMailbox
  private let onAppChange: (AppChange) -> Void
  private var suspensions: Set<Suspension> = []
  private var pendingScreenChange: DispatchWorkItem?
  private var mouseMonitor: Any?

  init(mailbox: EventMailbox, onAppChange: @escaping (AppChange) -> Void) {
    self.mailbox = mailbox
    self.onAppChange = onAppChange
  }

  func start() {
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
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
      [mailbox] event in
      mailbox.post(
        .mouseButtonChanged(
          isPressed: event.type == .leftMouseDown, location: Screens.mouseLocation()))
    }
  }

  func stop() {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    NotificationCenter.default.removeObserver(self)
    DistributedNotificationCenter.default().removeObserver(self)
    if let mouseMonitor {
      NSEvent.removeMonitor(mouseMonitor)
    }
    mouseMonitor = nil
    pendingScreenChange?.cancel()
  }

  private func scheduleMonitorRefresh() {
    pendingScreenChange?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.pendingScreenChange = nil
        self.mailbox.post(.monitorsChanged(Screens.monitors()))
      }
    }
    pendingScreenChange = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.screenSettleDelay, execute: work)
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
    mailbox.post(.appHiddenChanged(ProcessID(rawValue: app.processIdentifier), isHidden: true))
  }

  @objc private func applicationUnhidden(_ notification: Notification) {
    guard let app = application(in: notification) else { return }
    mailbox.post(.appHiddenChanged(ProcessID(rawValue: app.processIdentifier), isHidden: false))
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
    mailbox.post(.sessionChanged(isActive: suspensions.isEmpty))
    if suspensions.isEmpty {
      scheduleMonitorRefresh()
    }
  }

  private func application(in notification: Notification) -> NSRunningApplication? {
    notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
  }
}
