struct TreeLayout: LayoutEngine {
  var root: Container

  init(windows order: [WindowID], context: LayoutContext) {
    root = Container(
      orientation: context.settings.tree.orientation ?? context.monitorAxis ?? .horizontal,
      children: order.map { Child(.window($0)) })
    normalize(context)
  }
}

extension TreeLayout {
  var workspaceLayout: WorkspaceLayout { .tree(self) }

  var windows: [WindowID] { root.windows }

  var isEmpty: Bool { !root.containsWindows }

  func contains(_ window: WindowID) -> Bool {
    root.contains(window)
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    root.arrangement(context)
  }

  func selectionOutline(_ context: LayoutContext, in arrangement: Arrangement) -> SelectionOutline?
  {
    guard let selection = context.selection,
      let path = target(of: selection.window, context: context),
      case .container(let container) = root.node(at: path),
      let frame = arrangement.rects[path]
    else { return nil }
    return SelectionOutline(frame: frame, windows: container.windows.filter(context.tiled.contains))
  }

  private func target(of window: WindowID, context: LayoutContext) -> TreePath? {
    guard let path = root.path(to: window) else { return nil }
    guard let selection = context.selection, selection.window == window else { return path }
    return Array(path.dropLast(min(selection.depth, path.count - 1)))
  }

  func neighbor(of id: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    target(of: id, context: context).flatMap { root.neighbor(at: $0, direction, context: context) }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    root.path(to: target).map { root.container(at: $0.dropLast()).axis }
  }

  func pruned(keeping windows: Set<WindowID>) -> TreeLayout {
    var layout = self
    layout.root = root.pruned(keeping: windows)
    return layout
  }

  mutating func insert(
    _ id: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext
  ) {
    if let anchor = neighbor ?? context.mostRecent(of: root.windows),
      var path = root.path(to: anchor)
    {
      if side != .before {
        path[path.count - 1] += 1
      }
      root.insert(.window(id), at: path)
    } else {
      root.children.append(Child(.window(id), weight: root.averageWeight))
    }
    normalize(context)
  }

  mutating func remove(_ id: WindowID, context: LayoutContext) {
    root.remove(id)
    normalize(context)
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    root.swap(first, second)
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    root.replace(window, with: replacement)
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    let path = window.flatMap { target(of: $0, context: context) }
    switch edit {
    case .move(let direction):
      guard let path else { throw .needsTiledWindow }
      return move(path, direction, context: context)
    case .resize(let dimension, let amount):
      guard let path else { throw .needsTiledWindow }
      root.resize(at: path, dimension, amount, context: context)
    case .balanceSizes:
      root.balance()
    case .orientation(let orientations):
      guard let path else { throw .needsTiledWindow }
      turn(path, to: orientations, context: context)
    }
    return .done
  }

  mutating func apply(_ command: TreeCommand, to window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    let path = window.flatMap { target(of: $0, context: context) }
    switch command {
    case .focusParent:
      return try select(levels: 1, above: window, context: context)
    case .focusChild:
      return try select(levels: -1, above: window, context: context)
    case .flatten:
      root.children = root.windows.map { Child(.window($0)) }
      normalize(context)
    case .split where context.settings.tree.normalizes:
      throw .needsSetting("normalize = false in [layout.tree]")
    case .split(let split):
      guard let path else { throw .needsTiledWindow }
      self.split(path, split)
    case .joinWith(let direction):
      guard let path else { throw .needsTiledWindow }
      return join(path, direction, context: context)
    case .containerLayout(let layouts):
      guard let path else { throw .needsTiledWindow }
      root.modifyContainer(at: path.dropLast()) { $0.layout = $0.nextLayout(in: layouts) }
      normalize(context)
    }
    return .done
  }

  private func select(levels: Int, above window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    guard let window, let path = root.path(to: window) else { throw .needsTiledWindow }
    let depth = context.selection.flatMap { $0.window == window ? $0.depth : nil } ?? 0
    return .select(depth: min(max(depth + levels, 0), path.count - 1))
  }

  mutating func resize(
    _ id: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    root.resize(id, from: origin, to: frame, laidOutAt: laidOut, context: context)
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    normalize(context)
  }

  private mutating func normalize(_ context: LayoutContext) {
    if context.settings.tree.normalizes {
      root.normalize(alternatingOrientation: true)
    } else {
      root.removeEmptyContainers()
    }
  }

  private mutating func move(_ path: TreePath, _ direction: Direction, context: LayoutContext)
    -> EditOutcome
  {
    let root = self.root
    let node = root.node(at: path)
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let parentPath = Array(path[..<depth])
      let index = path[depth]
      let parent = root.container(at: parentPath)
      guard parent.axis == direction.orientation else { continue }
      if depth == path.count - 1 {
        guard let sibling = parent.sibling(of: index, direction, context: context) else { continue }
        switch parent.children[sibling].node {
        case .window(let other):
          guard case .container = node else { return .swap(with: other) }
          self.root.modifyContainer(at: parentPath) {
            $0.children[sibling].node = node
            $0.children[index].node = .window(other)
          }
        case .container:
          self.root.removeChild(at: path)
          enter(
            node, at: parentPath + [sibling > index ? sibling - 1 : sibling], direction, context)
        }
      } else {
        self.root.removeChild(at: path)
        self.root.insert(node, at: parentPath + [direction.isForward ? index + 1 : index])
      }
      normalize(context)
      return .done
    }
    guard root.axis != direction.orientation,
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

  private mutating func enter(
    _ node: Node, at path: TreePath, _ direction: Direction, _ context: LayoutContext
  ) {
    let container = root.container(at: path)
    let position =
      container.axis == direction.orientation
      ? (direction.isForward ? 0 : container.children.count)
      : context.activeChild(of: container).map { $0 + 1 } ?? container.children.count
    root.insert(node, at: path + [position])
  }

  private func nearestSibling(of path: TreePath, _ direction: Direction, context: LayoutContext)
    -> (depth: Int, index: Int)?
  {
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let parent = root.container(at: path[..<depth])
      if parent.axis == direction.orientation,
        let sibling = parent.sibling(of: path[depth], direction, context: context)
      {
        return (depth, sibling)
      }
    }
    return nil
  }

  private mutating func join(_ path: TreePath, _ direction: Direction, context: LayoutContext)
    -> EditOutcome
  {
    guard let (depth, sibling) = nearestSibling(of: path, direction, context: context) else {
      return .done
    }
    let parentPath = Array(path[..<depth])
    let node = root.node(at: path)
    root.removeChild(at: path)
    let index = depth == path.count - 1 && sibling > path[depth] ? sibling - 1 : sibling
    switch root.node(at: parentPath + [index]) {
    case .container:
      enter(node, at: parentPath + [index], direction, context)
    case .window(let other):
      root.modifyContainer(at: parentPath) { parent in
        let pair = [Child(node), Child(.window(other))]
        parent.children[index].node = .container(
          Container(
            orientation: parent.axis.opposite,
            children: direction.isForward ? pair : pair.reversed()))
      }
    }
    normalize(context)
    return .done
  }

  private mutating func turn(
    _ path: TreePath, to orientations: [Orientation], context: LayoutContext
  ) {
    var parent = Array(path.dropLast())
    let showedTabs = root.container(at: parent).showsTabs
    var orientation = root.turn(at: parent, to: orientations)
    if context.settings.tree.normalizes, !showedTabs {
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
        case .toggle: parent.axis.opposite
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
}
