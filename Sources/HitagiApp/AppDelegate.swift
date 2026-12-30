import AppKit
import HitagiCore
import HitagiPlatform
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private static let accessibilitySettings = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
  private static let menuBarIcon = {
    let image =
      NSImage(data: Data(PackageResources.MenuBarIcon_svg))
      ?? NSImage(systemSymbolName: "character.ja", accessibilityDescription: nil)!
    image.isTemplate = true
    image.accessibilityDescription = "Hitagi"
    return image
  }()

  private let windowManager: WindowManager
  private let observesOnly: Bool
  private var statusItem: NSStatusItem?
  private let menu = NSMenu()
  private var workspaceItems: [NSMenuItem] = []
  private let accessibilityItem = NSMenuItem(
    title: "Grant Accessibility Access…", action: #selector(openAccessibilitySettings),
    keyEquivalent: "")
  private let configErrorItem = NSMenuItem()
  private let secureInputItem = NSMenuItem(
    title: "Secure Input: Add Ctrl to Hotkeys", action: nil, keyEquivalent: "")
  private let pauseItem = NSMenuItem(
    title: "Pause Hitagi", action: #selector(togglePause), keyEquivalent: "")
  private let openConfigItem = NSMenuItem()
  private let launchAtLoginItem = NSMenuItem(
    title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
  private var signalSources: [any DispatchSourceSignal] = []
  private var status: Status?

  init(options: WindowManager.Options) {
    windowManager = WindowManager(options: options)
    observesOnly = options.observesOnly
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.imagePosition = .imageOnly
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
      withTitle: "Quit Hitagi",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quit.target = NSApp
    menu.delegate = self
    item.menu = menu
    statusItem = item
    render()

    windowManager.onStatusChange = { [weak self] status in
      self?.status = status
      self?.render()
    }
    installSignalHandlers()
    windowManager.start()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    windowManager.terminate { NSApp.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    let editor = FileManager.default.displayName(
      atPath: windowManager.configEditor.path(percentEncoded: false))
    openConfigItem.title = "Open Config in \(editor)"
    launchAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    renderWorkspaceItems()
  }

  @objc private func openConfig() {
    Task {
      do {
        try await windowManager.openConfig()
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
    windowManager.send([.reloadConfig])
  }

  @objc private func togglePause() {
    guard let status else { return }
    windowManager.send([.enable(status.isEnabled ? .off : .on)])
  }

  @objc private func openAccessibilitySettings() {
    NSWorkspace.shared.open(Self.accessibilitySettings)
  }

  @objc private func focusWorkspace(_ sender: NSMenuItem) {
    guard let name = sender.representedObject as? WorkspaceName else { return }
    windowManager.send([.workspace(.name(name))])
  }

  private func render() {
    let configErrors = status?.configErrors ?? []
    let needsAttention = status?.isAccessibilityGranted == false || !configErrors.isEmpty
    let blocksHotkeys = !observesOnly && status?.isSecureInputEnabled == true
    let isPaused = status.map { !$0.isEnabled } ?? false
    if let button = statusItem?.button {
      let style = status?.menuBarStyle ?? .icon
      let stateIcon =
        needsAttention
        ? MenuBarLabel.symbol("exclamationmark.triangle", description: "Warning")
        : isPaused
          ? MenuBarLabel.symbol("pause.circle", description: "Paused")
          : blocksHotkeys ? MenuBarLabel.symbol("lock.shield", description: "Secure Input") : nil
      let label = MenuBarLabel(
        icon: stateIcon ?? (style == .icon ? Self.menuBarIcon : nil),
        items: isPaused ? [] : labelItems(style: style))
      button.image = label.image
      button.toolTip = label.toolTip
    }
    accessibilityItem.isHidden = status?.isAccessibilityGranted ?? true
    configErrorItem.title = configErrors.first?.description ?? ""
    configErrorItem.subtitle =
      configErrors.count > 1
      ? "and \(configErrors.count - 1) more; hitagi-cli config show lists them all" : nil
    configErrorItem.isHidden = configErrors.isEmpty
    secureInputItem.isHidden = !blocksHotkeys
    pauseItem.title = isPaused ? "Resume Hitagi" : "Pause Hitagi"
  }

  private func labelItems(style: MenuBarStyle) -> [MenuBarLabel.Item] {
    var items: [MenuBarLabel.Item] = []
    if style != .icon, let status, !status.groups.isEmpty {
      let groups = observesOnly ? status.groups.map(Self.withoutColumns) : status.groups
      items.append(.workspaces(groups))
      if let scroll = status.scroll, !observesOnly {
        items.append(.columns(scroll))
      }
    }
    if let mode = status?.mode, mode != .main {
      items.append(.text("\(mode)"))
    }
    if observesOnly {
      items.append(.text("observing"))
    }
    return items
  }

  private static func withoutColumns(_ group: WorkspaceGroup) -> WorkspaceGroup {
    var group = group
    for index in group.workspaces.indices {
      group.workspaces[index].scroll = nil
    }
    return group
  }

  private func renderWorkspaceItems() {
    for item in workspaceItems {
      menu.removeItem(item)
    }
    workspaceItems = []
    let monitors = windowManager.monitorStatuses.filter { !$0.workspaces.isEmpty }
    let canSwitch = status.map { $0.isEnabled && $0.isAccessibilityGranted } ?? false
    for monitor in monitors {
      workspaceItems.append(.sectionHeader(title: monitors.count > 1 ? monitor.name : "Workspaces"))
      for workspace in monitor.workspaces {
        let item = NSMenuItem(
          title: workspace.name.rawValue, action: canSwitch ? #selector(focusWorkspace(_:)) : nil,
          keyEquivalent: "")
        item.target = self
        item.representedObject = workspace.name
        item.state = workspace.isFocused ? .on : workspace.isVisible ? .mixed : .off
        if !workspace.apps.isEmpty {
          item.subtitle = workspace.apps.joined(separator: ", ")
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
