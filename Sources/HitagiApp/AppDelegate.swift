import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
  private var statusItem: NSStatusItem?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "hitagi"

    let menu = NSMenu()
    let quit = menu.addItem(
      withTitle: "Quit hitagi",
      action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q"
    )
    quit.target = NSApp
    item.menu = menu

    statusItem = item
  }
}
