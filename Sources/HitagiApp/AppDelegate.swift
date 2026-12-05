import AppKit
import HitagiCore
import HitagiPlatform
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private static let accessibilitySettings = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

  private let driver: CoreDriver
  private let observesOnly: Bool
  private var statusItem: NSStatusItem?
  private let accessibilityItem = NSMenuItem(
    title: "Grant Accessibility Access…", action: #selector(openAccessibilitySettings),
    keyEquivalent: "")
  private let configErrorItem = NSMenuItem()
  private let pauseItem = NSMenuItem(
    title: "Pause hitagi", action: #selector(togglePause), keyEquivalent: "")
  private let openConfigItem = NSMenuItem()
  private let launchAtLoginItem = NSMenuItem(
    title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
  private var signalSources: [any DispatchSourceSignal] = []
  private var status: Status?

  init(options: CoreDriver.Options) {
    driver = CoreDriver(options: options)
    observesOnly = options.observesOnly
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    if observesOnly {
      menu.addItem(
        withTitle: "Observing only: windows are not moved", action: nil, keyEquivalent: "")
      menu.addItem(.separator())
    }
    for item in [accessibilityItem, configErrorItem] {
      item.isHidden = true
      item.image = NSImage(
        systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
      item.target = self
      menu.addItem(item)
    }
    configErrorItem.action = #selector(openConfig)
    pauseItem.target = self
    menu.addItem(pauseItem)
    menu.addItem(.separator())
    openConfigItem.action = #selector(openConfig)
    openConfigItem.keyEquivalent = ","
    openConfigItem.target = self
    menu.addItem(openConfigItem)
    let reload = menu.addItem(
      withTitle: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r")
    reload.target = self
    if Bundle.main.bundleIdentifier != nil {
      menu.addItem(.separator())
      launchAtLoginItem.target = self
      menu.addItem(launchAtLoginItem)
    }
    menu.addItem(.separator())
    let quit = menu.addItem(
      withTitle: "Quit hitagi",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quit.target = NSApp
    menu.delegate = self
    item.menu = menu
    statusItem = item
    render()

    driver.onStatusChange = { [weak self] status in
      self?.status = status
      self?.render()
    }
    installSignalHandlers()
    driver.start()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    driver.terminate { NSApp.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let editor = FileManager.default.displayName(
      atPath: driver.configEditor.path(percentEncoded: false))
    openConfigItem.title = "Open Config in \(editor)"
    launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
  }

  @objc private func openConfig() {
    Task {
      do {
        try await driver.openConfig()
      } catch {
        NSApp.activate()
        NSAlert(error: error).runModal()
      }
    }
  }

  @objc private func toggleLaunchAtLogin() {
    let service = SMAppService.mainApp
    do {
      if service.status == .enabled {
        try service.unregister()
      } else {
        try service.register()
      }
    } catch {
      NSApp.activate()
      NSAlert(error: error).runModal()
    }
    if service.status == .requiresApproval {
      SMAppService.openSystemSettingsLoginItems()
    }
  }

  @objc private func reloadConfig() {
    driver.reloadConfig()
  }

  @objc private func togglePause() {
    guard let status else { return }
    driver.setEnabled(!status.isEnabled)
  }

  @objc private func openAccessibilitySettings() {
    NSWorkspace.shared.open(Self.accessibilitySettings)
  }

  private func render() {
    let needsAttention = status.map { !$0.isAccessibilityGranted || $0.configError != nil } ?? false
    let isPaused = status.map { !$0.isEnabled } ?? false
    var title = status?.workspace ?? "hitagi"
    if let mode = status?.mode, mode != Config.mainMode {
      title += " · \(mode)"
    }
    if observesOnly {
      title += " (observing)"
    }
    if let button = statusItem?.button {
      button.title = title
      button.image =
        needsAttention
        ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Warning")
        : isPaused
          ? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "Paused") : nil
      button.imagePosition = .imageLeading
    }
    accessibilityItem.isHidden = status?.isAccessibilityGranted ?? true
    configErrorItem.title = status?.configError ?? ""
    configErrorItem.isHidden = status?.configError == nil
    pauseItem.title = isPaused ? "Resume hitagi" : "Pause hitagi"
  }

  private func installSignalHandlers() {
    signal(SIGPIPE, SIG_IGN)
    for number in [SIGINT, SIGTERM] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler {
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
      }
      source.resume()
      signalSources.append(source)
    }
  }
}
