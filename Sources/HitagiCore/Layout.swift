struct LayoutContext {
  var area: Rect?
  var monitorAxis: Orientation?
  var innerGap: Double
  var tiled: Set<WindowID>
  var recency: [WindowID: Int]
  var knownFrames: [WindowID: Rect] = [:]
  var settings: LayoutSettings
  var selection: Selection?

  func participates(_ node: Node) -> Bool {
    node.containsAny(of: tiled)
  }

  func recency(of node: Node) -> Int {
    node.windows.lazy.compactMap { recency[$0] }.min() ?? .max
  }

  func mostRecent(of windows: [WindowID]) -> WindowID? {
    windows.lazy
      .filter(tiled.contains)
      .compactMap { id in recency[id].map { (id, $0) } }
      .min { $0.1 < $1.1 }?.0
  }

  func activeChild(of container: Container) -> Int? {
    container.children.indices
      .filter { participates(container.children[$0].node) }
      .min { recency(of: container.children[$0].node) < recency(of: container.children[$1].node) }
  }

  func representative(of node: Node) -> WindowID? {
    node.windows.filter(tiled.contains).min { (recency[$0] ?? .max) < (recency[$1] ?? .max) }
  }
}

struct Selection: Hashable {
  var window: WindowID
  var depth: Int
}

struct TabStrip: Hashable {
  var frame: Rect
  var orientation: Orientation
  var windows: [WindowID]
  var active: Int
}

struct Arrangement {
  var frames: [WindowID: Rect] = [:]
  var rects: [TreePath: Rect] = [:]
  var tabStrips: [TabStrip] = []
  var concealedFrames: [WindowID: Rect] = [:]
}

private let tabHeight = 24.0

extension Container {
  func frames(in rect: Rect, context: LayoutContext) -> [WindowID: Rect] {
    arrangement(in: rect, context: context).frames
  }

  func arrangement(in rect: Rect, context: LayoutContext) -> Arrangement {
    var arrangement = Arrangement()
    layOut(in: rect.rounded(), at: [], context: context, into: &arrangement)
    return arrangement
  }

  fileprivate func layOut(
    in rect: Rect, at path: TreePath, context: LayoutContext, into arrangement: inout Arrangement
  ) {
    arrangement.rects[path] = rect
    let visible = children.indices.filter { context.participates(children[$0].node) }
    guard !visible.isEmpty else { return }
    if showsTabs {
      layOutTabs(visible, in: rect, at: path, context: context, into: &arrangement)
    } else {
      layOutTiles(visible, in: rect, at: path, context: context, into: &arrangement)
    }
  }

  private func layOutTiles(
    _ visible: [Int], in rect: Rect, at path: TreePath, context: LayoutContext,
    into arrangement: inout Arrangement
  ) {
    let axis = orientation
    let length = rect.length(along: axis)
    let fitting = (length / Double(max(visible.count - 1, 1))).rounded(.down)
    let gap = min(context.innerGap.rounded(), fitting)
    let start = rect.start(along: axis)
    let available = max(0, length - gap * Double(visible.count - 1))
    let weights = visible.map { children[$0].weight > 0 ? children[$0].weight : 0 }
    let total = weights.reduce(0, +)
    var accumulated = 0.0
    for (position, index) in visible.enumerated() {
      let weight = total > 0 ? weights[position] : 1
      let sum = total > 0 ? total : Double(visible.count)
      let from = (available * accumulated / sum).rounded()
      accumulated += weight
      let to = (available * accumulated / sum).rounded()
      let span = rect.withSpan(
        start: start + from + gap * Double(position), length: to - from, along: axis)
      children[index].node.place(
        in: span, at: path + [index], context: context, into: &arrangement)
    }
  }

  private func layOutTabs(
    _ visible: [Int], in rect: Rect, at path: TreePath, context: LayoutContext,
    into arrangement: inout Arrangement
  ) {
    let active = context.activeChild(of: self) ?? visible[0]
    let rows = orientation == .vertical ? Double(visible.count) : 1
    let bar = min(tabHeight * rows, rect.height)
    arrangement.tabStrips.append(
      TabStrip(
        frame: rect.withSpan(start: rect.minY, length: bar, along: .vertical),
        orientation: orientation,
        windows: visible.compactMap { context.representative(of: children[$0].node) },
        active: visible.firstIndex(of: active) ?? 0))
    let offset = min(bar + context.innerGap.rounded(), rect.height)
    let content = rect.withSpan(
      start: rect.minY + offset, length: rect.height - offset, along: .vertical)
    children[active].node.place(
      in: content, at: path + [active], context: context, into: &arrangement)
    for index in visible where index != active {
      for id in children[index].node.windows where context.tiled.contains(id) {
        arrangement.concealedFrames[id] = content
      }
    }
  }
}

extension Node {
  fileprivate func place(
    in rect: Rect, at path: TreePath, context: LayoutContext, into arrangement: inout Arrangement
  ) {
    switch self {
    case .window(let id):
      arrangement.rects[path] = rect
      arrangement.frames[id] = rect
    case .container(let container):
      container.layOut(in: rect, at: path, context: context, into: &arrangement)
    }
  }
}
