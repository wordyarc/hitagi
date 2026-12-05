struct LayoutContext {
  var area: Rect?
  var monitorAxis: Orientation?
  var innerGap: Double
  var tiled: Set<WindowID>
  var recency: [WindowID: Int]
  var knownFrames: [WindowID: Rect] = [:]
  var settings: LayoutSettings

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
}

extension Container {
  func frames(in rect: Rect, context: LayoutContext) -> [WindowID: Rect] {
    var frames: [WindowID: Rect] = [:]
    layOut(in: rect.rounded(), context: context, into: &frames)
    return frames
  }

  fileprivate func layOut(
    in rect: Rect, context: LayoutContext, into frames: inout [WindowID: Rect]
  ) {
    let visible = children.filter { context.participates($0.node) }
    guard !visible.isEmpty else { return }
    let axis = orientation
    let length = rect.length(along: axis)
    let fitting = (length / Double(max(visible.count - 1, 1))).rounded(.down)
    let gap = min(context.innerGap.rounded(), fitting)
    let start = rect.start(along: axis)
    let available = max(0, length - gap * Double(visible.count - 1))
    let weights = visible.map { $0.weight > 0 ? $0.weight : 0 }
    let total = weights.reduce(0, +)
    var accumulated = 0.0
    for (position, child) in visible.enumerated() {
      let weight = total > 0 ? weights[position] : 1
      let sum = total > 0 ? total : Double(visible.count)
      let from = (available * accumulated / sum).rounded()
      accumulated += weight
      let to = (available * accumulated / sum).rounded()
      let span = rect.withSpan(
        start: start + from + gap * Double(position), length: to - from, along: axis)
      child.node.place(in: span, context: context, into: &frames)
    }
  }
}

extension Node {
  fileprivate func place(
    in rect: Rect, context: LayoutContext, into frames: inout [WindowID: Rect]
  ) {
    switch self {
    case .window(let id): frames[id] = rect
    case .container(let container): container.layOut(in: rect, context: context, into: &frames)
    }
  }
}
