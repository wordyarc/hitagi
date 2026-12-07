import AppKit
import HitagiCore

struct MenuBarLabel {
  enum Item {
    case text(String)
    case columns(ScrollStatus)
  }

  var icon: NSImage?
  var items: [Item]

  private static let height = 18.0
  private static let iconWidth = height
  private static let symbolSize = 16.0
  private static let iconSpacing = 1.0
  private static let separator = " · "

  static func symbol(_ name: String, description: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: description)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular))
  }

  var image: NSImage {
    let font = NSFont.menuBarFont(ofSize: 0)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: NSColor.black,
    ]
    let baseline = (Self.height - font.capHeight) / 2 + font.descender
    var x = 0.0
    var steps: [() -> Void] = []
    func text(_ string: String) {
      let text = NSAttributedString(string: string, attributes: attributes)
      let origin = NSPoint(x: x, y: baseline)
      steps.append { text.draw(at: origin) }
      x += text.size().width
    }
    if let icon {
      let origin = NSPoint(
        x: ((Self.iconWidth - icon.size.width) / 2).rounded(),
        y: ((Self.height - icon.size.height) / 2).rounded(.up))
      steps.append { icon.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1) }
      x += Self.iconWidth + (items.isEmpty ? 0 : Self.iconSpacing)
    }
    for (index, item) in items.enumerated() {
      if index > 0 {
        text(Self.separator)
      }
      switch item {
      case .text(let string):
        text(string)
      case .columns(let scroll):
        let strip = ColumnStrip(scroll)
        let origin = x.rounded()
        steps.append { strip.draw(at: origin, height: Self.height) }
        x = origin + strip.width
      }
    }
    let width = max(x.rounded(.up), Self.iconWidth)
    let inset = ((width - x) / 2).rounded()
    let image = NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.saveGState()
      defer { context.restoreGState() }
      context.translateBy(x: inset, y: 0)
      for step in steps {
        step()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = description
    return image
  }

  var description: String {
    let parts =
      [icon?.accessibilityDescription]
      + items.map { item in
        switch item {
        case .text(let string): string
        case .columns(let scroll): ColumnStrip(scroll).description
        }
      }
    return parts.compactMap(\.self).joined(separator: ", ")
  }

  var toolTip: String? {
    items.contains { if case .columns = $0 { true } else { false } } ? description : nil
  }
}

private struct ColumnStrip {
  private static let barWidth = 2.0
  private static let barHeight = 8.0
  private static let gap = 3.0
  private static let stroke = 1.5
  private static let padding = 2.5
  private static let frameHeight = 16.0
  private static let cornerRadius = 4.0
  private static let dimmed = 0.45

  let scroll: ScrollStatus

  init(_ scroll: ScrollStatus) {
    self.scroll = scroll
  }

  private var frameWidth: Double {
    let visible = Double(scroll.visibleColumns.count)
    let content = max(visible * Self.barWidth + (visible - 1) * Self.gap, 0)
    return 2 * (Self.stroke + Self.padding) + content
  }

  var width: Double {
    let outside = Double(scroll.columnCount - scroll.visibleColumns.count)
    return outside * (Self.barWidth + Self.gap) + frameWidth
  }

  var description: String {
    if let focused = scroll.focusedColumn {
      "column \(focused + 1) of \(scroll.columnCount)"
    } else {
      scroll.columnCount == 1 ? "1 column" : "\(scroll.columnCount) columns"
    }
  }

  func draw(at origin: Double, height: Double) {
    var x = origin
    func bar(_ index: Int) {
      let alpha = index == scroll.focusedColumn ? 1 : Self.dimmed
      NSColor.black.withAlphaComponent(alpha).setFill()
      let rect = NSRect(
        x: x, y: (height - Self.barHeight) / 2, width: Self.barWidth, height: Self.barHeight)
      NSBezierPath(roundedRect: rect, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2).fill()
      x += Self.barWidth
    }
    for index in 0..<scroll.visibleColumns.lowerBound {
      bar(index)
      x += Self.gap
    }
    let frame = NSRect(
      x: x, y: (height - Self.frameHeight) / 2, width: frameWidth, height: Self.frameHeight)
    let outline = NSBezierPath(
      roundedRect: frame.insetBy(dx: Self.stroke / 2, dy: Self.stroke / 2),
      xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    outline.lineWidth = Self.stroke
    NSColor.black.setStroke()
    outline.stroke()
    x += Self.stroke + Self.padding
    for index in scroll.visibleColumns {
      if index > scroll.visibleColumns.lowerBound {
        x += Self.gap
      }
      bar(index)
    }
    x = frame.maxX
    for index in scroll.visibleColumns.upperBound..<scroll.columnCount {
      x += Self.gap
      bar(index)
    }
  }
}
