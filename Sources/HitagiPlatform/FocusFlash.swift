import AppKit
import HitagiCore

@MainActor
final class FocusFlash {
  private static let thickness = 4.0
  private static let windowCornerRadius = 10.0
  private static let holdDuration = 0.15
  private static let fadeDuration = 0.25

  private lazy var panel = makePanel()
  private var generation = 0

  func show(around frame: Rect, gap: Double) {
    let outset = min(gap / 2, Self.thickness)
    let rect = CocoaCoordinates.cocoaRect(frame, primaryHeight: Screens.primaryHeight)
      .insetBy(dx: -outset, dy: -outset)
    generation += 1
    let current = generation
    panel.contentView?.layer?.borderColor = NSColor.controlAccentColor.cgColor
    panel.contentView?.layer?.cornerRadius = Self.windowCornerRadius + outset
    panel.setFrame(rect, display: false)
    panel.alphaValue = 1
    panel.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdDuration) { [weak self] in
      MainActor.assumeIsolated { self?.fade(current) }
    }
  }

  private func fade(_ flash: Int) {
    guard flash == generation else { return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeDuration
      panel.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, flash == self.generation else { return }
        self.panel.orderOut(nil)
      }
    }
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: true)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .transient]
    let view = NSView()
    view.wantsLayer = true
    view.layer?.borderWidth = Self.thickness
    panel.contentView = view
    return panel
  }
}
