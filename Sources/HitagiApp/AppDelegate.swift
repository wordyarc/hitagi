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
  private let menu = NSMenu()
  private var workspaceItems: [NSMenuItem] = []
  private let accessibilityItem = NSMenuItem(
    title: "Grant Accessibility Access…", action: #selector(openAccessibilitySettings),
    keyEquivalent: "")
  private let configErrorItem = NSMenuItem()
  private let secureInputItem = NSMenuItem(
    title: "Secure Input Blocks Hotkeys", action: nil, keyEquivalent: "")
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
    secureInputItem.isHidden = true
    secureInputItem.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
    secureInputItem.subtitle = "A password field or a terminal's Secure Keyboard Entry holds it"
    menu.addItem(secureInputItem)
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

  @objc private func focusWorkspace(_ sender: NSMenuItem) {
    guard let name = sender.representedObject as? String else { return }
    driver.focusWorkspace(name)
  }

  private func render() {
    let needsAttention = status.map { !$0.isAccessibilityGranted || $0.configError != nil } ?? false
    let blocksHotkeys = !observesOnly && status?.isSecureInputEnabled == true
    let isPaused = status.map { !$0.isEnabled } ?? false
    if let button = statusItem?.button {
      button.attributedTitle = title()
      button.image =
        needsAttention
        ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Warning")
        : blocksHotkeys
          ? NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "Secure Input")
          : isPaused
            ? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "Paused") : nil
      button.imagePosition = .imageLeading
    }
    accessibilityItem.isHidden = status?.isAccessibilityGranted ?? true
    configErrorItem.title = status?.configError ?? ""
    configErrorItem.isHidden = status?.configError == nil
    secureInputItem.isHidden = !blocksHotkeys
    pauseItem.title = isPaused ? "Resume hitagi" : "Pause hitagi"
    renderWorkspaceItems()
  }

  private func title() -> NSAttributedString {
    let font = NSFont.menuBarFont(ofSize: 0)
    let title = NSMutableAttributedString()
    func append(_ text: String, color: NSColor = .labelColor, font: NSFont = font) {
      title.append(
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
    }
    let groups = (status?.monitors ?? [])
      .map { $0.workspaces.filter { $0.isVisible || $0.windowCount > 0 } }
      .filter { !$0.isEmpty }
    if groups.isEmpty {
      append(status?.workspace ?? "hitagi")
    }
    let focusedFont = NSFont.systemFont(ofSize: font.pointSize, weight: .bold)
    for (index, group) in groups.enumerated() {
      if index > 0 {
        append(" | ", color: .tertiaryLabelColor)
      }
      for (position, workspace) in group.enumerated() {
        if position > 0 {
          append(" ")
        }
        append(
          workspace.name,
          color: workspace.isVisible ? .labelColor : .secondaryLabelColor,
          font: workspace.isFocused ? focusedFont : font)
      }
    }
    if let mode = status?.mode, mode != Config.mainMode {
      append(" · \(mode)")
    }
    if observesOnly {
      append(" (observing)")
    }
    return title
  }

  private func renderWorkspaceItems() {
    for item in workspaceItems {
      menu.removeItem(item)
    }
    workspaceItems = []
    let monitors = (status?.monitors ?? []).filter { !$0.workspaces.isEmpty }
    let canSwitch = status.map { $0.isEnabled && $0.isAccessibilityGranted } ?? false
    for monitor in monitors {
      workspaceItems.append(.sectionHeader(title: monitors.count > 1 ? monitor.name : "Workspaces"))
      for workspace in monitor.workspaces {
        let item = NSMenuItem(
          title: workspace.name, action: canSwitch ? #selector(focusWorkspace(_:)) : nil,
          keyEquivalent: "")
        item.target = self
        item.representedObject = workspace.name
        item.state = workspace.isFocused ? .on : workspace.isVisible ? .mixed : .off
        if workspace.windowCount > 0 {
          item.badge = NSMenuItemBadge(count: workspace.windowCount)
        }
        workspaceItems.append(item)
      }
    }
    if !workspaceItems.isEmpty {
      workspaceItems.append(.separator())
    }
    let index = menu.index(of: pauseItem)
    for (offset, item) in workspaceItems.enumerated() {
      menu.insertItem(item, at: index + offset)
    }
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
