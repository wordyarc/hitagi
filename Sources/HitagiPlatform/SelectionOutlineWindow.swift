import AppKit
import HitagiCore

@MainActor
final class SelectionOutlineWindow {
  private static let lineWidth = 3.0

  private var outline: SelectionOutline?
  private var window: OverlayWindow?

  func show(_ outline: SelectionOutline?) {
    self.outline = outline
    refresh()
  }

  func refresh() {
    guard let outline else {
      window?.hide()
      return
    }
    let window = self.window ?? OverlayWindow(Self.makeWindow())
    self.window = window
    var onScreen = OnScreenWindows()
    window.show(
      at: outline.frame.inset(by: Insets(all: -Self.lineWidth)), over: outline.windows,
      onScreen: &onScreen)
  }

  private static func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.animationBehavior = .none
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.utilityWindow)) - 1)
    window.collectionBehavior = [.stationary, .ignoresCycle]
    window.contentView = OutlineView()
    return window
  }

  private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
      let inset = lineWidth / 2
      let path = NSBezierPath(
        roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: lineWidth * 2,
        yRadius: lineWidth * 2)
      path.lineWidth = lineWidth
      NSColor.controlAccentColor.setStroke()
      path.stroke()
    }
  }
}
