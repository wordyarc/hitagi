struct Column: Hashable, Sendable, Codable {
  var windows: [WindowID]
  private(set) var width: Double
  private(set) var widthBeforeMaximizing: Double?

  init(_ windows: [WindowID], width: Double) {
    self.windows = windows
    self.width = width
  }
}

struct ScrollLayout: TilingEngine {
  var columns: [Column] = []
  var anchor: WindowID?
  var scroll = 0.0
}

extension ScrollLayout {
  init(windows order: [WindowID], context: LayoutContext) {
    self.init(columns: order.map { Column([$0], width: context.settings.scroll.columnWidth) })
    arrange(context)
  }

  var kind: LayoutKind { .scroll }
  var tiling: Tiling { .scroll(self) }

  var windows: [WindowID] {
    columns.flatMap(\.windows)
  }

  func contains(_ window: WindowID) -> Bool {
    column(of: window) != nil
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    Arrangement(frames: frames(context))
  }

  func column(of window: WindowID) -> Int? {
    columns.firstIndex { $0.windows.contains(window) }
  }

  func frames(_ context: LayoutContext) -> [WindowID: Rect] {
    guard let area = context.area else { return [:] }
    let starts = starts(along: area.width, context: context)
    let left = area.minX - viewStart(at: starts)
    var frames: [WindowID: Rect] = [:]
    for (index, column) in columns.enumerated() where column.isLaidOut(in: context) {
      let rect = Rect(
        x: left + starts[index], y: area.minY,
        width: column.length(along: area.width, gap: context.innerGap), height: area.height)
      frames.merge(column.stack.frames(in: rect, context: context)) { _, new in new }
    }
    return frames
  }

  func neighbor(of window: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    guard let index = column(of: window) else { return nil }
    switch direction.orientation {
    case .horizontal:
      return laidOutColumn(beside: index, direction, context: context).flatMap {
        columns[$0].activeWindow(in: context)
      }
    case .vertical:
      return columns[index].laidOutWindow(beside: window, direction, context: context)
    }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    column(of: target) == nil ? nil : .horizontal
  }

  func pruned(keeping windows: Set<WindowID>) -> ScrollLayout {
    var strip = self
    strip.columns = columns.compactMap { column in
      var column = column
      column.windows.removeAll { !windows.contains($0) }
      return column.windows.isEmpty ? nil : column
    }
    if let anchor, !windows.contains(anchor) {
      strip.anchor = nil
      strip.scroll = 0
    }
    return strip
  }

  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext
  ) {
    let index =
      (neighbor ?? context.mostRecent(of: windows)).flatMap(column(of:)).map {
        side == .before ? $0 : $0 + 1
      } ?? columns.count
    columns.insert(Column([window], width: context.settings.scroll.columnWidth), at: index)
    reveal(window, context: context)
  }

  mutating func remove(_ window: WindowID, context: LayoutContext) {
    guard let index = column(of: window) else { return }
    func removal(_ strip: inout ScrollLayout) {
      strip.columns[index].windows.removeAll { $0 == window }
      if strip.columns[index].windows.isEmpty {
        strip.columns.remove(at: index)
      }
    }
    if window == anchor {
      keepingView(context, removal)
    } else {
      removal(&self)
    }
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    guard let a = column(of: first), let b = column(of: second),
      let i = columns[a].windows.firstIndex(of: first),
      let j = columns[b].windows.firstIndex(of: second)
    else { return }
    columns[a].windows[i] = second
    columns[b].windows[j] = first
    anchor = anchor.map { $0 == first ? second : $0 == second ? first : $0 }
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    guard let index = column(of: window) else { return }
    columns[index].windows = columns[index].windows.map { $0 == window ? replacement : $0 }
    if anchor == window {
      anchor = replacement
    }
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    -> EditResult
  {
    switch edit {
    case .move(let direction):
      guard let window else { return .needsTiledWindow }
      return move(window, direction, context: context)
    case .resize(let dimension, let amount):
      guard let window else { return .needsTiledWindow }
      switch dimension {
      case .width, .smart:
        guard let index = column(of: window), let view = context.area?.width else { return .done }
        let length = columns[index].length(along: view, gap: context.innerGap)
        columns[index].resize(to: width(ofLength: amount.applied(to: length), along: view, context))
      case .height, .smartOpposite:
        return .unsupported
      }
    case .balanceSizes:
      for index in columns.indices {
        columns[index].resize(to: context.settings.scroll.columnWidth)
      }
    case .orientation:
      return .unsupported
    case .joinWith, .split, .containerLayout, .flatten:
      return .needsLayout(.tree)
    case .masterSize, .masterCount:
      return .needsLayout(.master)
    case .consumeOrExpel(let direction):
      guard let window else { return .needsTiledWindow }
      consumeOrExpel(window, direction, context: context)
    case .columnWidth(let change):
      guard let window else { return .needsTiledWindow }
      guard let index = column(of: window) else { return .done }
      let presets = context.settings.scroll.presetColumnWidths
      columns[index].resize(to: columns[index].width(after: change, presets: presets))
    case .maximizeColumn(let toggle):
      guard let window else { return .needsTiledWindow }
      guard let index = column(of: window) else { return .done }
      columns[index].setMaximized(toggle.resolve(columns[index].isMaximized))
    case .centerColumn:
      guard let window else { return .needsTiledWindow }
      center(window, context: context)
    }
    return .done
  }

  mutating func resize(
    _ window: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    guard abs(frame.width - origin.width) >= 1, let index = column(of: window),
      let view = context.area?.width
    else { return }
    let before = columns[index].length(along: view, gap: context.innerGap)
    keepingView(context) { strip in
      strip.columns[index].resize(to: strip.width(ofLength: frame.width, along: view, context))
    }
    if abs(frame.minX - origin.minX) >= 1 {
      scroll -= columns[index].length(along: view, gap: context.innerGap) - before
    }
  }

  mutating func arrange(_ context: LayoutContext) {
    if let active = context.mostRecent(of: windows) {
      reveal(active, context: context)
    }
  }

  private mutating func move(_ window: WindowID, _ direction: Direction, context: LayoutContext)
    -> EditResult
  {
    guard let index = column(of: window) else { return .done }
    switch direction.orientation {
    case .horizontal:
      guard let target = laidOutColumn(beside: index, direction, context: context) else {
        return .atEdge(direction)
      }
      keepingView(context) { strip in
        strip.columns.insert(strip.columns.remove(at: index), at: target)
      }
    case .vertical:
      guard
        let other = columns[index].laidOutWindow(beside: window, direction, context: context),
        let from = columns[index].windows.firstIndex(of: window),
        let to = columns[index].windows.firstIndex(of: other)
      else { return .atEdge(direction) }
      columns[index].windows.swapAt(from, to)
    }
    return .done
  }

  private mutating func consumeOrExpel(
    _ window: WindowID, _ direction: Direction, context: LayoutContext
  ) {
    guard direction.orientation == .horizontal, let index = column(of: window) else { return }
    let isAlone = columns[index].windows.allSatisfy { $0 == window || !context.tiled.contains($0) }
    if isAlone {
      guard let target = laidOutColumn(beside: index, direction, context: context) else { return }
      keepingView(context) { strip in
        strip.columns[target].windows.append(window)
        strip.columns[index].windows.removeAll { $0 == window }
        if strip.columns[index].windows.isEmpty {
          strip.columns.remove(at: index)
        }
      }
    } else {
      keepingView(context) { strip in
        strip.columns[index].windows.removeAll { $0 == window }
        strip.columns.insert(
          Column([window], width: context.settings.scroll.columnWidth),
          at: direction.isForward ? index + 1 : index)
      }
    }
  }

  private mutating func reveal(_ window: WindowID, context: LayoutContext) {
    guard let index = column(of: window), let view = context.area?.width else { return }
    let starts = starts(along: view, context: context)
    let offset = anchor == window ? scroll : starts[index] - viewStart(at: starts)
    let width = columns[index].length(along: view, gap: context.innerGap)
    anchor = window
    scroll = width >= view ? 0 : min(max(offset, 0), view - width)
  }

  private mutating func center(_ window: WindowID, context: LayoutContext) {
    guard let index = column(of: window), let view = context.area?.width else { return }
    anchor = window
    scroll = max((view - columns[index].length(along: view, gap: context.innerGap)) / 2, 0)
  }

  private mutating func keepingView(
    _ context: LayoutContext, _ change: (inout ScrollLayout) -> Void
  ) {
    let view = context.area?.width
    let start = view.map { viewStart(at: starts(along: $0, context: context)) }
    let index = anchor.flatMap(column(of:))
    change(&self)
    if anchor.flatMap(column(of:)) == nil {
      anchor = columns.isEmpty ? nil : columns[min(index ?? 0, columns.count - 1)].windows.first
    }
    guard let anchor, let column = column(of: anchor) else {
      scroll = 0
      return
    }
    if let view, let start {
      scroll = starts(along: view, context: context)[column] - start
    }
  }

  private func laidOutColumn(beside index: Int, _ direction: Direction, context: LayoutContext)
    -> Int?
  {
    let step = direction.isForward ? 1 : -1
    var candidate = index + step
    while columns.indices.contains(candidate) {
      if columns[candidate].isLaidOut(in: context) { return candidate }
      candidate += step
    }
    return nil
  }

  private func width(ofLength length: Double, along view: Double, _ context: LayoutContext)
    -> Double
  {
    Column.clamped((length + context.innerGap) / (view + context.innerGap))
  }

  private func starts(along view: Double, context: LayoutContext) -> [Double] {
    var x = 0.0
    return columns.map { column in
      let start = x
      if column.isLaidOut(in: context) {
        x += column.length(along: view, gap: context.innerGap) + context.innerGap
      }
      return start
    }
  }

  private func viewStart(at starts: [Double]) -> Double {
    (anchor.flatMap(column(of:)).map { starts[$0] } ?? 0) - scroll
  }
}

extension Column {
  static func clamped(_ width: Double) -> Double {
    min(max(width, 0.05), 1)
  }

  var isMaximized: Bool {
    widthBeforeMaximizing != nil
  }

  mutating func resize(to width: Double) {
    self.width = width
    widthBeforeMaximizing = nil
  }

  mutating func setMaximized(_ maximized: Bool) {
    switch (maximized, widthBeforeMaximizing) {
    case (true, nil):
      widthBeforeMaximizing = width
      width = 1
    case (false, let restored?):
      resize(to: restored)
    default:
      break
    }
  }

  func length(along view: Double, gap: Double) -> Double {
    max((view + gap) * width - gap, 1)
  }

  func isLaidOut(in context: LayoutContext) -> Bool {
    windows.contains(where: context.tiled.contains)
  }

  var stack: Container {
    Container(orientation: .vertical, children: windows.map { Child(.window($0)) })
  }

  func activeWindow(in context: LayoutContext) -> WindowID? {
    context.mostRecent(of: windows) ?? windows.first(where: context.tiled.contains)
  }

  func laidOutWindow(beside window: WindowID, _ direction: Direction, context: LayoutContext)
    -> WindowID?
  {
    let laidOut = windows.filter(context.tiled.contains)
    guard let position = laidOut.firstIndex(of: window) else { return nil }
    let target = position + (direction.isForward ? 1 : -1)
    return laidOut.indices.contains(target) ? laidOut[target] : nil
  }

  func width(after change: ColumnWidth, presets: [Double]) -> Double {
    switch change {
    case .share(let amount):
      return Column.clamped(amount.applied(to: width))
    case .preset(.next):
      let sorted = presets.sorted()
      return sorted.first { $0 > width + 0.001 } ?? sorted.first ?? width
    case .preset(.previous):
      let sorted = presets.sorted()
      return sorted.last { $0 < width - 0.001 } ?? sorted.last ?? width
    }
  }
}
