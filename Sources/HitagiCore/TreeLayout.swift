enum TreeStyle: Hashable, Sendable, Codable {
  case dwindle
  case master
  case tree

  var kind: LayoutKind {
    switch self {
    case .dwindle: .dwindle
    case .master: .master
    case .tree: .tree
    }
  }
}

struct MasterState: Hashable, Sendable, Codable {
  var position = MasterPosition.left
  var orientation: Orientation?
  var count: Int?
}

struct TreeLayout: Hashable, Sendable, Codable {
  var style: TreeStyle
  var root: Container
  var master = MasterState()

  init(_ style: TreeStyle, windows order: [WindowID], context: LayoutContext) {
    self.style = style
    let configured = style == .tree ? context.settings.tree.orientation : nil
    root = Container(orientation: configured ?? context.monitorAxis ?? .horizontal)
    switch style {
    case .tree, .master:
      root.children = order.map { Child(.window($0)) }
    case .dwindle:
      var previous: WindowID?
      for id in order {
        if let previous {
          divide(
            previous, with: id, along: splitAxis(of: previous, context: context), before: false)
        } else {
          root.children = [Child(.window(id))]
        }
        previous = id
      }
    }
    normalize(context)
  }
}

extension TreeLayout {
  var order: [WindowID] {
    style == .master ? masterOrder().children.flatMap(\.node.windows) : root.windows
  }

  func frames(_ context: LayoutContext) -> [WindowID: Rect] {
    arrangement(context).frames
  }

  func tabStrips(_ context: LayoutContext) -> [TabStrip] {
    arrangement(context).tabStrips
  }

  func concealedFrames(_ context: LayoutContext) -> [WindowID: Rect] {
    arrangement(context).concealedFrames
  }

  private func arrangement(_ context: LayoutContext) -> Arrangement {
    context.area.map { root.arrangement(in: $0, context: context) } ?? Arrangement()
  }

  func selectionLimit(of window: WindowID) -> Int? {
    guard style == .tree, let path = root.path(to: window) else { return nil }
    return path.count - 1
  }

  func selectedFrame(_ context: LayoutContext) -> SelectionOutline? {
    guard let selection = context.selection,
      let path = target(of: selection.window, context: context),
      case .container(let container) = root.node(at: path),
      let frame = arrangement(context).rects[path]
    else { return nil }
    return SelectionOutline(frame: frame, windows: container.windows.filter(context.tiled.contains))
  }

  private func target(of window: WindowID, context: LayoutContext) -> TreePath? {
    guard let path = root.path(to: window) else { return nil }
    guard style == .tree, let selection = context.selection, selection.window == window else {
      return path
    }
    return Array(path.dropLast(min(selection.depth, path.count - 1)))
  }

  func neighbor(of id: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    guard var path = target(of: id, context: context) else { return nil }
    while let index = path.popLast() {
      let parent = root.container(at: path)
      guard parent.orientation == direction.orientation else { continue }
      if let sibling = parent.sibling(of: index, direction, context: context) {
        return parent.children[sibling].node.edgeWindow(facing: direction, context: context)
      }
    }
    return nil
  }

  func dropAxis(beside target: WindowID, frame: Rect) -> Orientation? {
    guard let path = root.path(to: target) else { return nil }
    return style == .dwindle ? frame.longAxis : root.container(at: path.dropLast()).orientation
  }

  func pruned(keeping windows: Set<WindowID>) -> TreeLayout {
    var layout = self
    layout.root = root.pruned(keeping: windows)
    return layout
  }

  mutating func insert(
    _ id: WindowID, beside neighbor: WindowID?, before: Bool?, context: LayoutContext
  ) {
    let recent = context.mostRecent(of: root.windows)
    switch style {
    case .tree:
      if let anchor = neighbor ?? recent, var path = root.path(to: anchor) {
        if before != true {
          path[path.count - 1] += 1
        }
        root.insert(.window(id), at: path)
      } else {
        root.children.append(Child(.window(id), weight: root.averageWeight))
      }
    case .dwindle:
      if let anchor = neighbor ?? recent ?? root.windows.last {
        divide(
          anchor, with: id, along: splitAxis(of: anchor, context: context),
          before: before ?? context.settings.dwindle.placesNewWindowFirst)
      } else {
        root = Container(
          orientation: context.monitorAxis ?? .horizontal, children: [Child(.window(id))])
      }
    case .master:
      var order = masterOrder().children
      let index =
        neighbor.flatMap { neighbor in order.firstIndex { $0.node == .window(neighbor) } }
        .map { before == true ? $0 : $0 + 1 }
        ?? (context.settings.master.placesNewWindowInMaster ? 0 : order.count)
      order.insert(Child(.window(id)), at: index)
      arrangeMaster(order: order, context: context)
    }
    normalize(context)
  }

  mutating func remove(_ id: WindowID, context: LayoutContext) {
    root.remove(id)
    normalize(context)
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    guard let a = root.path(to: first), let b = root.path(to: second) else { return }
    root.modifyContainer(at: a.dropLast()) { $0.children[a[a.count - 1]].node = .window(second) }
    root.modifyContainer(at: b.dropLast()) { $0.children[b[b.count - 1]].node = .window(first) }
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    root.replace(window, with: replacement)
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    -> EditResult
  {
    let path = window.flatMap { target(of: $0, context: context) }
    switch edit {
    case .move(let direction):
      guard let window, let path else { return .needsTiledWindow }
      return move(window, at: path, direction, context: context)
    case .resize(let dimension, let amount):
      guard let path else { return .needsTiledWindow }
      resize(path, dimension, amount, context: context)
    case .balanceSizes:
      root.balance()
      arrangeMaster(share: context.settings.master.size, context: context)
    case .orientation(let orientations) where style == .master:
      master.orientation = orientations.cycled(after: master.position.orientation)
      arrangeMaster(context: context)
    case .orientation(let orientations):
      guard let path else { return .needsTiledWindow }
      turn(path, to: orientations, context: context)
    case .containerLayout(let layouts):
      guard style == .tree else { return .needsLayout(.tree) }
      guard let path else { return .needsTiledWindow }
      let parent = path.dropLast()
      let layout = layouts.cycled(after: root.container(at: parent).layout)
      root.modifyContainer(at: parent) { $0.layout = layout }
      normalize(context)
    case .joinWith(let direction):
      guard style == .tree else { return .needsLayout(.tree) }
      guard let path else { return .needsTiledWindow }
      return join(path, direction, context: context)
    case .split(let split):
      guard style == .tree else { return .needsLayout(.tree) }
      guard !context.settings.tree.normalizes else {
        return .needsSetting("normalize = false in [layout.tree]")
      }
      guard let path else { return .needsTiledWindow }
      self.split(path, split)
    case .flatten:
      guard style == .tree else { return .needsLayout(.tree) }
      root.children = root.windows.map { Child(.window($0)) }
      normalize(context)
    case .masterSize(let amount):
      guard style == .master else { return .needsLayout(.master) }
      let share = masterOrder().share ?? context.settings.master.size
      arrangeMaster(share: amount.applied(to: share), context: context)
    case .masterCount(let amount):
      guard style == .master else { return .needsLayout(.master) }
      let laidOut = max(root.windows.filter(context.tiled.contains).count, 1)
      let current = min(master.count ?? context.settings.master.count, laidOut)
      master.count =
        switch amount {
        case .by(let delta): min(max(current + delta, 1), laidOut)
        case .to(let count): max(count, 1)
        }
      arrangeMaster(context: context)
    case .consumeOrExpel, .columnWidth, .centerColumn:
      return .needsLayout(.scroll)
    }
    return .done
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

  mutating func arrange(_ context: LayoutContext) {
    arrangeMaster(context: context)
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    let current = context.settings.master
    if previous.master.position != current.position { master.orientation = nil }
    if previous.master.count != current.count { master.count = nil }
    if previous.master.size != current.size { arrangeMaster(share: current.size, context: context) }
    normalize(context)
  }

  private mutating func normalize(_ context: LayoutContext) {
    switch style {
    case .tree where context.settings.tree.normalizes: root.normalize(alternatingOrientation: true)
    case .tree: root.removeEmptyContainers()
    case .dwindle: root.normalize(alternatingOrientation: false)
    case .master: arrangeMaster(context: context)
    }
  }

  private func splitAxis(of anchor: WindowID, context: LayoutContext) -> Orientation {
    (frames(context)[anchor] ?? context.knownFrames[anchor])?.longAxis ?? .horizontal
  }

  private mutating func divide(
    _ anchor: WindowID, with id: WindowID, along axis: Orientation, before: Bool
  ) {
    guard let path = root.path(to: anchor) else { return }
    let index = path[path.count - 1]
    root.modifyContainer(at: path.dropLast()) { parent in
      if parent.children.count == 1 {
        parent.orientation = axis
        parent.children.insert(
          Child(.window(id), weight: parent.children[index].weight),
          at: before ? index : index + 1)
      } else {
        let pair = [Child(.window(anchor)), Child(.window(id))]
        parent.children[index].node = .container(
          Container(orientation: axis, children: before ? pair.reversed() : pair))
      }
    }
  }

  private func masterOrder() -> (children: [Child], share: Double?) {
    let position = master.position
    guard root.orientation == position.orientation, root.children.count == 2,
      case .container(let first) = root.children[0].node,
      case .container(let second) = root.children[1].node
    else {
      return (root.leaves, nil)
    }
    let (masters, stack) = position.isLast ? (second, first) : (first, second)
    let total = root.children[0].weight + root.children[1].weight
    let share = total > 0 ? root.children[position.isLast ? 1 : 0].weight / total : nil
    return (masters.leaves + stack.leaves, share)
  }

  private mutating func arrangeMaster(
    order: [Child]? = nil, share: Double? = nil, context: LayoutContext
  ) {
    guard style == .master else { return }
    let current = masterOrder()
    let order = order ?? current.children
    let share = min(max(share ?? current.share ?? context.settings.master.size, 0.05), 0.95)
    let configured =
      context.settings.master.position ?? (context.monitorAxis == .vertical ? .top : .left)
    let position = master.orientation.map(configured.turned(to:)) ?? configured
    let count = master.count ?? context.settings.master.count
    var split = order.count
    var masters = 0
    for (index, child) in order.enumerated() where context.participates(child.node) {
      masters += 1
      if masters == count {
        split = index + 1
        break
      }
    }
    let axis = position.orientation
    let areas = [
      Child(
        .container(Container(orientation: axis.opposite, children: Array(order[..<split]))),
        weight: share),
      Child(
        .container(Container(orientation: axis.opposite, children: Array(order[split...]))),
        weight: 1 - share),
    ]
    root = Container(orientation: axis, children: position.isLast ? areas.reversed() : areas)
    master.position = position
  }

  private mutating func move(
    _ id: WindowID, at path: TreePath, _ direction: Direction, context: LayoutContext
  ) -> EditResult {
    switch style {
    case .tree:
      return moveInTree(path, direction, context: context)
    case .dwindle:
      return moveInDwindle(id, direction, context: context)
    case .master:
      return neighbor(of: id, direction, context: context).map { .swap(with: $0) }
        ?? .atEdge(direction)
    }
  }

  private mutating func moveInDwindle(
    _ id: WindowID, _ direction: Direction, context: LayoutContext
  ) -> EditResult {
    guard let target = neighbor(of: id, direction, context: context) else {
      return .atEdge(direction)
    }
    guard let origin = frames(context)[id] ?? context.knownFrames[id] else { return .done }
    root.remove(id)
    normalize(context)
    let frame = frames(context)[target] ?? context.knownFrames[target] ?? origin
    let axis = frame.longAxis
    let before =
      axis == direction.orientation
      ? !direction.isForward : origin.middle(along: axis) < frame.middle(along: axis)
    divide(target, with: id, along: axis, before: before)
    normalize(context)
    return .done
  }

  private mutating func moveInTree(_ path: TreePath, _ direction: Direction, context: LayoutContext)
    -> EditResult
  {
    let root = self.root
    let node = root.node(at: path)
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let parentPath = Array(path[..<depth])
      let index = path[depth]
      let parent = root.container(at: parentPath)
      guard parent.orientation == direction.orientation else { continue }
      if depth == path.count - 1 {
        guard let sibling = parent.sibling(of: index, direction, context: context) else { continue }
        switch parent.children[sibling].node {
        case .window(let other):
          guard case .container = node else { return .swap(with: other) }
          self.root.modifyContainer(at: parentPath) {
            $0.children[sibling].node = node
            $0.children[index].node = .window(other)
          }
        case .container(let container):
          self.root.removeChild(at: path)
          let target = parentPath + [sibling > index ? sibling - 1 : sibling]
          let position: Int
          if container.orientation == direction.orientation {
            position = direction.isForward ? 0 : container.children.count
          } else {
            position = context.activeChild(of: container).map { $0 + 1 } ?? container.children.count
          }
          self.root.insert(node, at: target + [position])
        }
      } else {
        self.root.removeChild(at: path)
        self.root.insert(node, at: parentPath + [direction.isForward ? index + 1 : index])
      }
      normalize(context)
      return .done
    }
    guard root.orientation != direction.orientation,
      root.windows.count(where: context.tiled.contains)
        > node.windows.count(where: context.tiled.contains)
    else {
      guard case .container = node else { return .atEdge(direction) }
      return .done
    }
    var rest = root
    rest.removeChild(at: path)
    let moved = Child(node)
    self.root = Container(
      orientation: direction.orientation,
      children: direction.isForward
        ? [Child(.container(rest)), moved] : [moved, Child(.container(rest))]
    )
    normalize(context)
    return .done
  }

  private mutating func join(_ path: TreePath, _ direction: Direction, context: LayoutContext)
    -> EditResult
  {
    let parentPath = Array(path.dropLast())
    let index = path[path.count - 1]
    let parent = root.container(at: parentPath)
    guard parent.orientation == direction.orientation,
      let sibling = parent.sibling(of: index, direction, context: context)
    else { return .done }
    if case .container = parent.children[sibling].node {
      return moveInTree(path, direction, context: context)
    }
    root.modifyContainer(at: parentPath) { container in
      let low = min(index, sibling)
      let high = max(index, sibling)
      let joined = Container(
        orientation: container.orientation.opposite,
        children: [Child(container.children[low].node), Child(container.children[high].node)]
      )
      let weight = container.children[sibling].weight
      container.children.remove(at: high)
      container.children[low] = Child(.container(joined), weight: weight)
    }
    normalize(context)
    return .done
  }

  private mutating func turn(
    _ path: TreePath, to orientations: [Orientation], context: LayoutContext
  ) {
    var parent = Array(path.dropLast())
    let container = root.container(at: parent)
    var orientation =
      container.showsTabs && orientations.contains(container.orientation)
      ? container.orientation : orientations.cycled(after: container.orientation)
    root.modifyContainer(at: parent) {
      $0.orientation = orientation
      $0.showsTabs = false
    }
    if style == .tree, context.settings.tree.normalizes, !container.showsTabs {
      while !parent.isEmpty {
        parent.removeLast()
        guard !root.container(at: parent).showsTabs else { break }
        orientation = orientation.opposite
        root.modifyContainer(at: parent) { $0.orientation = orientation }
      }
    }
    normalize(context)
  }

  private mutating func split(_ path: TreePath, _ split: Split) {
    let parentPath = path.dropLast()
    let index = path[path.count - 1]
    root.modifyContainer(at: parentPath) { parent in
      let orientation: Orientation =
        switch split {
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .toggle: parent.orientation.opposite
        }
      if parent.children.count == 1, !parent.showsTabs {
        parent.orientation = orientation
      } else {
        let child = parent.children[index]
        parent.children[index] = Child(
          .container(Container(orientation: orientation, children: [Child(child.node)])),
          weight: child.weight)
      }
    }
  }

  private mutating func resize(
    _ path: TreePath, _ dimension: ResizeDimension, _ amount: Adjustment<Double>,
    context: LayoutContext
  ) {
    let root = self.root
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
      self.root.modifyContainer(at: containerPath) { container in
        for (offset, index) in visible.enumerated() {
          container.children[index].weight =
            offset == position ? newWeight : weights[offset] * scale
        }
      }
      return
    }
  }

  private mutating func moveEdge(
    of id: WindowID, along axis: Orientation, forward: Bool, by offset: Double,
    context: LayoutContext
  ) {
    let root = self.root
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
      self.root.modifyContainer(at: containerPath) {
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

extension Container {
  fileprivate func sibling(of index: Int, _ direction: Direction, context: LayoutContext) -> Int? {
    let step = direction.isForward ? 1 : -1
    var candidate = index + step
    while children.indices.contains(candidate) {
      if context.participates(children[candidate].node) { return candidate }
      candidate += step
    }
    return nil
  }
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
