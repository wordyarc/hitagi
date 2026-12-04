struct LayoutContext {
  var innerGap: Double
  var accordionPadding: Double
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
    let visibleIndices = children.indices.filter { context.participates(children[$0].node) }
    guard !visibleIndices.isEmpty else { return }
    let visible = visibleIndices.map { children[$0] }
    let axis = orientation
    let start = rect.start(along: axis)
    let length = rect.length(along: axis)
    switch layout {
    case .tiles:
      let gap = context.innerGap.rounded()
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
    case .accordion:
      let activeIndex =
        context.activeChild(of: self).flatMap { visibleIndices.firstIndex(of: $0) } ?? 0
      let padding = context.accordionPadding.rounded()
      let leading = activeIndex > 0 ? padding : 0
      let trailing = activeIndex < visible.count - 1 ? padding : 0
      let childLength = max(0, length - leading - trailing)
      for (position, child) in visible.enumerated() {
        let offset: Double =
          if position < activeIndex { 0 } else if position == activeIndex { leading } else {
            leading + trailing
          }
        let span = rect.withSpan(start: start + offset, length: childLength, along: axis)
        child.node.place(in: span, context: context, into: &frames)
      }
    }
  }
}

extension Node {
  fileprivate func place(in rect: Rect, context: LayoutContext, into frames: inout [WindowID: Rect])
  {
    switch self {
    case .window(let id): frames[id] = rect
    case .container(let container): container.layOut(in: rect, context: context, into: &frames)
    }
  }
}
