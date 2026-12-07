import AppKit
import HitagiCore

struct MenuBarLabel {
  enum Item {
    case text(String)
    case columns(ScrollStatus)
    case workspaces([WorkspaceGroup])
  }

  var icon: NSImage?
  var items: [Item]

  static let dimmed = 0.45
  private static let symbolSize = 16.0
  private static let separator = " · "

  static func symbol(_ name: String, description: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: description)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular))
  }

  var image: NSImage {
    var canvas = LabelCanvas()
    if let icon {
      canvas.icon(icon, isFollowed: !items.isEmpty)
    }
    for (index, item) in items.enumerated() {
      if index > 0 {
        canvas.text(Self.separator)
      }
      switch item {
      case .text(let string):
        canvas.text(string)
      case .columns(let scroll):
        canvas.columns(scroll, collapsesOverflow: false)
      case .workspaces(let groups):
        canvas.workspaces(groups)
      }
    }
    let image = canvas.image
    image.isTemplate = true
    image.accessibilityDescription = description(groupSeparator: "; ")
    return image
  }

  var toolTip: String? {
    let groups = items.flatMap { item -> [WorkspaceGroup] in
      if case .workspaces(let groups) = item { groups } else { [] }
    }
    let showsColumns =
      items.contains { if case .columns = $0 { true } else { false } }
      || groups.contains { $0.workspaces.contains { $0.scroll != nil } }
    return groups.count > 1 || showsColumns ? description(groupSeparator: "\n") : nil
  }

  private func description(groupSeparator: String) -> String {
    let parts =
      [icon?.accessibilityDescription]
      + items.map { item in
        switch item {
        case .text(let string):
          string
        case .columns(let scroll):
          ColumnStrip(scroll).description
        case .workspaces(let groups):
          Self.describe(groups, separator: groupSeparator)
        }
      }
    return parts.compactMap(\.self).joined(separator: ", ")
  }

  private static func describe(_ groups: [WorkspaceGroup], separator: String) -> String {
    let marksFocus = groups.flatMap(\.workspaces).count > 1
    return groups.map { group in
      let workspaces = group.workspaces.map { describe($0, marksFocus: marksFocus) }
      return (group.monitorName.map { "\($0): " } ?? "") + workspaces.joined(separator: ", ")
    }.joined(separator: separator)
  }

  private static func describe(_ workspace: WorkspaceIndicator, marksFocus: Bool) -> String {
    let name = workspace.name.rawValue
    let state: String? =
      if workspace.isFocused {
        marksFocus ? "focused" : nil
      } else {
        workspace.isVisible ? nil : "hidden"
      }
    return [
      state.map { "\(name) (\($0))" } ?? name,
      workspace.scroll.map { ColumnStrip($0).description },
    ].compactMap(\.self).joined(separator: ", ")
  }
}

private struct LabelCanvas {
  private static let height = 18.0
  private static let iconWidth = height
  private static let iconSpacing = 1.0
  private static let spacing = 5.0
  private static let plateHeight = 16.0
  private static let platePadding = 4.0
  private static let cornerRadius = 4.0
  private static let stroke = 1.5
  private static let ruleHeight = 14.0
  private static let ruleInset = 2.0
  private static let ruleAlpha = 0.55

  private let font = NSFont.menuBarFont(ofSize: 0)
  private var x = 0.0
  private var steps: [() -> Void] = []

  private var baseline: Double {
    (Self.height - font.capHeight) / 2 + font.descender
  }

  var image: NSImage {
    let width = max(x.rounded(.up), Self.iconWidth)
    let inset = ((width - x) / 2).rounded()
    let steps = steps
    return NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.saveGState()
      defer { context.restoreGState() }
      context.translateBy(x: inset, y: 0)
      for step in steps {
        step()
      }
      return true
    }
  }

  mutating func icon(_ icon: NSImage, isFollowed: Bool) {
    let origin = NSPoint(
      x: (x + (Self.iconWidth - icon.size.width) / 2).rounded(),
      y: ((Self.height - icon.size.height) / 2).rounded(.up))
    steps.append { icon.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1) }
    x += Self.iconWidth + (isFollowed ? Self.iconSpacing : 0)
  }

  mutating func text(_ string: String, alpha: Double = 1) {
    let text = styled(string, alpha: alpha)
    let origin = NSPoint(x: x, y: baseline)
    steps.append { text.draw(at: origin) }
    x += text.size().width
  }

  mutating func columns(_ scroll: ScrollStatus, collapsesOverflow: Bool) {
    let strip = ColumnStrip(scroll, collapsesOverflow: collapsesOverflow)
    let origin = x.rounded()
    steps.append { strip.draw(at: origin, height: Self.height) }
    x = origin + strip.width
  }

  mutating func workspaces(_ groups: [WorkspaceGroup]) {
    for (number, group) in groups.enumerated() {
      if number > 0 {
        rule()
      }
      for (position, workspace) in group.workspaces.enumerated() {
        if position > 0 {
          x += Self.spacing
        }
        switch workspace.emphasis {
        case .plain: text(workspace.name.rawValue)
        case .dimmed: text(workspace.name.rawValue, alpha: MenuBarLabel.dimmed)
        case .filled: plate(workspace.name.rawValue, isFilled: true)
        case .outlined: plate(workspace.name.rawValue, isFilled: false)
        }
        if let scroll = workspace.scroll {
          x += Self.spacing
          columns(scroll, collapsesOverflow: true)
        }
      }
    }
  }

  private func styled(_ string: String, alpha: Double = 1) -> NSAttributedString {
    NSAttributedString(
      string: string,
      attributes: [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(alpha)])
  }

  private mutating func plate(_ string: String, isFilled: Bool) {
    let text = styled(string)
    let rect = NSRect(
      x: x.rounded(), y: (Self.height - Self.plateHeight) / 2,
      width: (text.size().width + 2 * Self.platePadding).rounded(.up), height: Self.plateHeight)
    let origin = NSPoint(x: rect.minX + Self.platePadding, y: baseline)
    steps.append {
      guard let context = NSGraphicsContext.current?.cgContext else { return }
      context.saveGState()
      defer { context.restoreGState() }
      NSColor.black.set()
      if isFilled {
        NSBezierPath(roundedRect: rect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
          .fill()
        context.setBlendMode(.destinationOut)
      } else {
        let outline = NSBezierPath(
          roundedRect: rect.insetBy(dx: Self.stroke / 2, dy: Self.stroke / 2),
          xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        outline.lineWidth = Self.stroke
        outline.stroke()
      }
      text.draw(at: origin)
    }
    x = rect.maxX
  }

  private mutating func rule() {
    let rect = NSRect(
      x: (x + Self.spacing + Self.ruleInset).rounded(), y: (Self.height - Self.ruleHeight) / 2,
      width: 1, height: Self.ruleHeight)
    steps.append {
      NSColor.black.withAlphaComponent(Self.ruleAlpha).setFill()
      rect.fill(using: .sourceOver)
    }
    x = rect.maxX + Self.ruleInset + Self.spacing
  }
}

private struct ColumnStrip {
  private enum Side {
    case bars(Range<Int>)
    case count(NSAttributedString)
  }

  private static let barWidth = 2.0
  private static let barHeight = 8.0
  private static let gap = 3.0
  private static let stroke = 1.5
  private static let padding = 2.5
  private static let frameHeight = 16.0
  private static let cornerRadius = 4.0
  private static let overflowLimit = 3
  private static var countFont: NSFont { .systemFont(ofSize: 10, weight: .semibold) }

  let scroll: ScrollStatus
  private let leading: Side
  private let trailing: Side

  init(_ scroll: ScrollStatus, collapsesOverflow: Bool = false) {
    self.scroll = scroll
    let before = 0..<scroll.visibleColumns.lowerBound
    let after = scroll.visibleColumns.upperBound..<scroll.columnCount
    leading = Self.side(before, count: "‹\(before.count)", collapses: collapsesOverflow)
    trailing = Self.side(after, count: "\(after.count)›", collapses: collapsesOverflow)
  }

  private static func side(_ columns: Range<Int>, count: String, collapses: Bool) -> Side {
    guard collapses, columns.count > overflowLimit else { return .bars(columns) }
    return .count(
      NSAttributedString(
        string: count,
        attributes: [
          .font: countFont, .foregroundColor: NSColor.black.withAlphaComponent(MenuBarLabel.dimmed),
        ]))
  }

  private static func width(of side: Side) -> Double {
    switch side {
    case .bars(let columns): Double(columns.count) * (barWidth + gap)
    case .count(let text): text.size().width + gap
    }
  }

  private var frameWidth: Double {
    let visible = Double(scroll.visibleColumns.count)
    let content = max(visible * Self.barWidth + (visible - 1) * Self.gap, 0)
    return 2 * (Self.stroke + Self.padding) + content
  }

  var width: Double {
    Self.width(of: leading) + frameWidth + Self.width(of: trailing)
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
      let alpha = index == scroll.focusedColumn ? 1 : MenuBarLabel.dimmed
      NSColor.black.withAlphaComponent(alpha).setFill()
      let rect = NSRect(
        x: x, y: (height - Self.barHeight) / 2, width: Self.barWidth, height: Self.barHeight)
      NSBezierPath(roundedRect: rect, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2).fill()
      x += Self.barWidth
    }
    func count(_ text: NSAttributedString) {
      let font = Self.countFont
      text.draw(at: NSPoint(x: x, y: (height - font.capHeight) / 2 + font.descender))
      x += text.size().width
    }
    switch leading {
    case .bars(let columns):
      for index in columns {
        bar(index)
        x += Self.gap
      }
    case .count(let text):
      count(text)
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
    switch trailing {
    case .bars(let columns):
      for index in columns {
        x += Self.gap
        bar(index)
      }
    case .count(let text):
      x += Self.gap
      count(text)
    }
  }
}
