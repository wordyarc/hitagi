import AppKit
import HitagiCore
import HitagiPlatform
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let driver: CoreDriver
  private let observesOnly: Bool
  private var statusItem: NSStatusItem?
  private let configErrorItem = NSMenuItem()
  private let openConfigItem = NSMenuItem()
  private let launchAtLoginItem = NSMenuItem(
    title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
  private var signalSources: [any DispatchSourceSignal] = []
  private var workspace = ""
  private var mode = Config.mainMode
  private var configError: String?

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
    configErrorItem.isHidden = true
    configErrorItem.image = NSImage(
      systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
    configErrorItem.action = #selector(openConfig)
    configErrorItem.target = self
    menu.addItem(configErrorItem)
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
    updateTitle()

    driver.onStateChange = { [weak self] change in self?.apply(change) }
    installSignalHandlers()
    driver.start()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    driver.terminate { NSApp.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }

  private func apply(_ change: StateChange) {
    switch change {
    case .workspaceFocused(let name): workspace = name
    case .modeChanged(let name): mode = name
    case .configReloaded(let error):
      configError = error
      configErrorItem.title = error ?? ""
      configErrorItem.isHidden = error == nil
    case .windowFocused: return
    }
    updateTitle()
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

  private func updateTitle() {
    var title = workspace.isEmpty ? "hitagi" : workspace
    if configError != nil {
      title = "⚠︎ " + title
    }
    if mode != Config.mainMode {
      title += " · \(mode)"
    }
    if observesOnly {
      title += " (observing)"
    }
    statusItem?.button?.title = title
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
