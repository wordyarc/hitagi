struct LayoutContext {
  var innerGap: Double
  var accordionPadding: Double
  var tabHeight: Double = 0
  var tiled: Set<WindowID>
  var recency: [WindowID: Int]

  func participates(_ node: Node) -> Bool {
    node.containsAny(of: tiled)
  }

  func recency(of node: Node) -> Int {
    node.windows.lazy.compactMap { recency[$0] }.min() ?? .max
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

struct Stack: Hashable {
  var frame: Rect
  var orientation: Orientation
  var windows: [WindowID]
  var active: Int
}

struct Arrangement {
  var frames: [WindowID: Rect] = [:]
  var stacks: [Stack] = []
}

extension Container {
  func frames(in rect: Rect, context: LayoutContext) -> [WindowID: Rect] {
    arrangement(in: rect, context: context).frames
  }

  func arrangement(in rect: Rect, context: LayoutContext) -> Arrangement {
    var arrangement = Arrangement()
    layOut(in: rect.rounded(), context: context, into: &arrangement)
    return arrangement
  }

  fileprivate func layOut(
    in rect: Rect, context: LayoutContext, into arrangement: inout Arrangement
  ) {
    let visibleIndices = children.indices.filter { context.participates(children[$0].node) }
    guard !visibleIndices.isEmpty else { return }
    let visible = visibleIndices.map { children[$0] }
    let axis = orientation
    let gap = context.innerGap.rounded()
    switch layout {
    case .tiles:
      let start = rect.start(along: axis)
      let available = max(0, rect.length(along: axis) - gap * Double(visible.count - 1))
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
        child.node.place(in: span, context: context, into: &arrangement)
      }
    case .accordion:
      let activeIndex =
        context.activeChild(of: self).flatMap { visibleIndices.firstIndex(of: $0) } ?? 0
      var rect = rect
      let rows = axis == .vertical ? Double(visible.count) : 1
      let barHeight = min(context.tabHeight.rounded() * rows, rect.height)
      if barHeight > 0, visible.count > 1 {
        arrangement.stacks.append(
          Stack(
            frame: rect.withSpan(start: rect.minY, length: barHeight, along: .vertical),
            orientation: axis,
            windows: visible.compactMap { context.representative(of: $0.node) },
            active: activeIndex))
        let offset = min(barHeight + gap, rect.height)
        rect = rect.withSpan(
          start: rect.minY + offset, length: rect.height - offset, along: .vertical)
      }
      let start = rect.start(along: axis)
      let padding = context.accordionPadding.rounded()
      let leading = activeIndex > 0 ? padding : 0
      let trailing = activeIndex < visible.count - 1 ? padding : 0
      let childLength = max(0, rect.length(along: axis) - leading - trailing)
      for (position, child) in visible.enumerated() {
        let offset: Double =
          if position < activeIndex { 0 } else if position == activeIndex { leading } else {
            leading + trailing
          }
        let span = rect.withSpan(start: start + offset, length: childLength, along: axis)
        child.node.place(in: span, context: context, into: &arrangement)
      }
    }
  }
}

extension Node {
  fileprivate func place(
    in rect: Rect, context: LayoutContext, into arrangement: inout Arrangement
  ) {
    switch self {
    case .window(let id): arrangement.frames[id] = rect
    case .container(let container): container.layOut(in: rect, context: context, into: &arrangement)
    }
  }
}
