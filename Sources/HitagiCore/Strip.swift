struct Column: Hashable, Sendable, Codable {
  var windows: [WindowID]
  var width: Double

  init(_ windows: [WindowID], width: Double) {
    self.windows = windows
    self.width = width
  }
}

struct StripLayout: Hashable, Sendable, Codable {
  var columns: [Column] = []
  var anchor: WindowID?
  var scroll = 0.0
}

extension StripLayout {
  var windows: [WindowID] {
    columns.flatMap(\.windows)
  }

  func column(of window: WindowID) -> Int? {
    columns.firstIndex { $0.windows.contains(window) }
  }

  func frames(in area: Rect, context: LayoutContext) -> [WindowID: Rect] {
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

  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, before: Bool, width: Double,
    context: LayoutContext
  ) {
    let index =
      (neighbor ?? context.mostRecent(of: windows)).flatMap(column(of:)).map {
        before ? $0 : $0 + 1
      } ?? columns.count
    columns.insert(Column([window], width: width), at: index)
  }

  mutating func remove(_ window: WindowID, along view: Double?, context: LayoutContext) {
    guard let index = column(of: window) else { return }
    func removal(_ strip: inout StripLayout) {
      strip.columns[index].windows.removeAll { $0 == window }
      if strip.columns[index].windows.isEmpty {
        strip.columns.remove(at: index)
      }
    }
    if window == anchor {
      keepingView(along: view, context: context, removal)
    } else {
      removal(&self)
    }
  }

  mutating func reveal(_ window: WindowID, along view: Double, context: LayoutContext) {
    guard let index = column(of: window) else { return }
    let starts = starts(along: view, context: context)
    let offset = starts[index] - viewStart(at: starts)
    let width = columns[index].length(along: view, gap: context.innerGap)
    anchor = window
    scroll = width >= view ? 0 : min(max(offset, 0), view - width)
  }

  mutating func center(_ window: WindowID, along view: Double, context: LayoutContext) {
    guard let index = column(of: window) else { return }
    anchor = window
    scroll = max((view - columns[index].length(along: view, gap: context.innerGap)) / 2, 0)
  }

  mutating func revealActiveColumn(along view: Double, context: LayoutContext) {
    if let active = context.mostRecent(of: windows) {
      reveal(active, along: view, context: context)
    }
  }

  mutating func keepingView(
    along view: Double?, context: LayoutContext, _ change: (inout StripLayout) -> Void
  ) {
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
  func length(along view: Double, gap: Double) -> Double {
    max((view + gap) * width - gap, 1)
  }

  func isLaidOut(in context: LayoutContext) -> Bool {
    windows.contains(where: context.tiled.contains)
  }

  var stack: Container {
    Container(orientation: .vertical, children: windows.map { Child(.window($0)) })
  }
}
