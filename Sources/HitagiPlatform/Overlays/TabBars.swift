import AppKit
import HitagiCore

@MainActor
final class TabBars {
  private let onScreen: OnScreenWindows
  private let onSelect: @MainActor (WindowID) -> Void
  private var bars: [TabBar] = []
  private var panels: [OverlayWindow] = []

  init(onScreen: OnScreenWindows, onSelect: @escaping @MainActor (WindowID) -> Void) {
    self.onScreen = onScreen
    self.onSelect = onSelect
  }

  func show(_ bars: [TabBar]) {
    self.bars = bars
    refresh()
  }

  func refresh() {
    while panels.count < bars.count {
      panels.append(OverlayWindow(makePanel(), onScreen: onScreen))
    }
    for (panel, bar) in zip(panels, bars) {
      (panel.window.contentView as? TabBarView)?.show(bar)
      panel.show(at: bar.frame, over: bar.tabs.map(\.window))
    }
    for panel in panels.dropFirst(bars.count) {
      panel.hide()
    }
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: true)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.animationBehavior = .none
    panel.becomesKeyOnlyIfNeeded = true
    panel.level = .normal
    panel.collectionBehavior = [.ignoresCycle, .stationary]
    let view = TabBarView()
    view.onSelect = { [weak self] in self?.onSelect($0) }
    panel.contentView = view
    return panel
  }
}

private final class TabBarView: NSView {
  private static let cornerRadius = 6.0
  private static let tabInset = 2.0
  private static let titleInset = 8.0

  var onSelect: (@MainActor (WindowID) -> Void)?
  private var orientation = Orientation.horizontal
  private var tabs: [TabBar.Tab] = []

  override var isFlipped: Bool { true }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  func show(_ bar: TabBar) {
    guard bar.orientation != orientation || bar.tabs != tabs else { return }
    orientation = bar.orientation
    tabs = bar.tabs
    needsDisplay = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard !tabs.isEmpty else { return }
    let background = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius,
      yRadius: Self.cornerRadius)
    NSColor.windowBackgroundColor.setFill()
    background.fill()
    NSColor.separatorColor.setStroke()
    background.stroke()
    let style = NSMutableParagraphStyle()
    style.alignment = orientation == .horizontal ? .center : .natural
    style.lineBreakMode = .byTruncatingTail
    let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    for (index, tab) in tabs.enumerated() {
      let rect = tabRect(at: index)
      if tab.isActive {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(
          roundedRect: rect.insetBy(dx: Self.tabInset, dy: Self.tabInset),
          xRadius: Self.cornerRadius - Self.tabInset, yRadius: Self.cornerRadius - Self.tabInset
        ).fill()
      } else if index > 0, !tabs[index - 1].isActive {
        NSColor.separatorColor.setFill()
        separator(before: rect).fill()
      }
      let title = NSAttributedString(
        string: tab.title,
        attributes: [
          .font: font, .paragraphStyle: style,
          .foregroundColor: tab.isActive
            ? NSColor.alternateSelectedControlTextColor : NSColor.secondaryLabelColor,
        ])
      let height = ceil(font.ascender - font.descender)
      title.draw(
        with: NSRect(
          x: rect.minX + Self.titleInset, y: rect.midY - height / 2,
          width: max(0, rect.width - 2 * Self.titleInset), height: height),
        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    guard let index = tabs.indices.first(where: { tabRect(at: $0).contains(point) }) else { return }
    onSelect?(tabs[index].window)
  }

  private func tabRect(at index: Int) -> NSRect {
    switch orientation {
    case .horizontal:
      let width = bounds.width / CGFloat(tabs.count)
      return NSRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
    case .vertical:
      let height = bounds.height / CGFloat(tabs.count)
      return NSRect(x: 0, y: CGFloat(index) * height, width: bounds.width, height: height)
    }
  }

  private func separator(before rect: NSRect) -> NSRect {
    switch orientation {
    case .horizontal:
      NSRect(x: rect.minX, y: rect.minY + rect.height / 4, width: 1, height: rect.height / 2)
    case .vertical:
      NSRect(
        x: rect.minX + Self.titleInset, y: rect.minY, width: rect.width - 2 * Self.titleInset,
        height: 1)
    }
  }
}
