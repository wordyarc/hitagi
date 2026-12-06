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
    node.windows.lazy.filter(tiled.contains).compactMap { recency[$0] }.min() ?? .max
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

  func arrangement(_ context: LayoutContext) -> Arrangement {
    context.area.map { arrangement(in: $0, context: context) } ?? Arrangement()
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

extension Container {
  func neighbor(at path: TreePath, _ direction: Direction, context: LayoutContext) -> WindowID? {
    var path = path
    while let index = path.popLast() {
      let parent = container(at: path)
      guard parent.orientation == direction.orientation else { continue }
      if let sibling = parent.sibling(of: index, direction, context: context) {
        return parent.children[sibling].node.edgeWindow(facing: direction, context: context)
      }
    }
    return nil
  }

  func sibling(of index: Int, _ direction: Direction, context: LayoutContext) -> Int? {
    let step = direction.isForward ? 1 : -1
    var candidate = index + step
    while children.indices.contains(candidate) {
      if context.participates(children[candidate].node) { return candidate }
      candidate += step
    }
    return nil
  }

  mutating func resize(
    at path: TreePath, _ dimension: ResizeDimension, _ amount: Adjustment<Double>,
    context: LayoutContext
  ) {
    let root = self
    let split =
      stride(from: path.count - 1, through: 0, by: -1).lazy
      .map { root.container(at: path[..<$0]) }
      .first { container in
        !container.showsTabs
          && container.children.count(where: { context.participates($0.node) }) > 1
      } ?? root.container(at: path.dropLast())
    let axis: Orientation =
      switch dimension {
      case .width: .horizontal
      case .height: .vertical
      case .smart: split.orientation
      case .smartOpposite: split.orientation.opposite
      }
    let rects = arrangement(context).rects
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let containerPath = Array(path[..<depth])
      let container = root.container(at: containerPath)
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      guard !container.showsTabs, container.orientation == axis, visible.count > 1 else {
        continue
      }
      let lengths = visible.map { rects[containerPath + [$0]]?.length(along: axis) ?? 0 }
      let total = lengths.reduce(0, +)
      let weights = visible.map { container.children[$0].weight }
      let totalWeight = weights.reduce(0, +)
      guard total > 0, totalWeight > 0, let position = visible.firstIndex(of: path[depth]) else {
        return
      }
      let minimum = total * 0.05
      let length = min(
        max(amount.applied(to: lengths[position]), minimum),
        total - minimum * Double(visible.count - 1))
      let newWeight = totalWeight * length / total
      let othersWeight = totalWeight - weights[position]
      let scale = othersWeight > 0 ? (totalWeight - newWeight) / othersWeight : 1
      modifyContainer(at: containerPath) { container in
        for (offset, index) in visible.enumerated() {
          container.children[index].weight =
            offset == position ? newWeight : weights[offset] * scale
        }
      }
      return
    }
  }

  mutating func resize(
    _ id: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    for axis in [Orientation.horizontal, .vertical] {
      if abs(frame.start(along: axis) - origin.start(along: axis)) >= 1 {
        moveEdge(
          of: id, along: axis, forward: false,
          by: frame.start(along: axis) - laidOut.start(along: axis), context: context)
      }
      if abs(frame.end(along: axis) - origin.end(along: axis)) >= 1 {
        moveEdge(
          of: id, along: axis, forward: true,
          by: frame.end(along: axis) - laidOut.end(along: axis), context: context)
      }
    }
  }

  private mutating func moveEdge(
    of id: WindowID, along axis: Orientation, forward: Bool, by offset: Double,
    context: LayoutContext
  ) {
    let root = self
    guard let path = root.path(to: id) else { return }
    let rects = arrangement(context).rects
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let containerPath = Array(path[..<depth])
      let container = root.container(at: containerPath)
      guard !container.showsTabs, container.orientation == axis else { continue }
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      guard let position = visible.firstIndex(of: path[depth]) else { return }
      let neighbour = position + (forward ? 1 : -1)
      guard visible.indices.contains(neighbour) else { continue }
      let lengths = visible.map { rects[containerPath + [$0]]?.length(along: axis) ?? 0 }
      let (own, other) = (visible[position], visible[neighbour])
      guard
        let weights = shiftedWeights(
          (container.children[own].weight, container.children[other].weight),
          lengths: (lengths[position], lengths[neighbour]),
          growth: forward ? offset : -offset,
          minimum: lengths.reduce(0, +) * 0.05
        )
      else { return }
      modifyContainer(at: containerPath) {
        $0.children[own].weight = weights.0
        $0.children[other].weight = weights.1
      }
      return
    }
  }
}

private func shiftedWeights(
  _ weights: (Double, Double), lengths: (Double, Double), growth: Double, minimum: Double
) -> (Double, Double)? {
  let pair = lengths.0 + lengths.1
  guard pair > 2 * minimum else { return nil }
  let length = min(max(lengths.0 + growth, minimum), pair - minimum)
  let weight = (weights.0 + weights.1) * length / pair
  return (weight, weights.0 + weights.1 - weight)
}

extension Node {
  fileprivate func edgeWindow(facing direction: Direction, context: LayoutContext) -> WindowID? {
    switch self {
    case .window(let id):
      return id
    case .container(let container):
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      let index =
        container.orientation == direction.orientation && !container.showsTabs
        ? (direction.isForward ? visible.first : visible.last)
        : context.activeChild(of: container)
      return index.flatMap {
        container.children[$0].node.edgeWindow(facing: direction, context: context)
      }
    }
  }
}
