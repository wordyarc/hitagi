import AppKit
import HitagiCore
import HitagiPlatform

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let driver: CoreDriver
  private let observesOnly: Bool
  private var statusItem: NSStatusItem?
  private let configErrorItem = NSMenuItem()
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
    configErrorItem.isEnabled = false
    configErrorItem.isHidden = true
    menu.addItem(configErrorItem)
    let reload = menu.addItem(
      withTitle: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r")
    reload.target = self
    menu.addItem(.separator())
    let quit = menu.addItem(
      withTitle: "Quit hitagi",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quit.target = NSApp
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
