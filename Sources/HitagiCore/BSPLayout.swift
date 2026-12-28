struct BSPLayout: LayoutEngine {
  private(set) var root: Container

  init(windows: [WindowID], context: LayoutContext) {
    root = Self.partition(windows[...], along: context.monitorAxis ?? .horizontal, context: context)
  }

  private static func partition(
    _ windows: ArraySlice<WindowID>, along axis: Orientation, context: LayoutContext
  ) -> Container {
    guard windows.count > 2, let first = windows.first else {
      return Container(orientation: axis, children: windows.map { Child(.window($0)) })
    }
    let next = context.tiled.contains(first) ? axis.opposite : axis
    let rest = partition(windows.dropFirst(), along: next, context: context)
    return Container(orientation: axis, children: [Child(.window(first)), Child(.container(rest))])
  }

  var workspaceLayout: WorkspaceLayout { .bsp(self) }
  var windows: [WindowID] { root.windows }
  var isEmpty: Bool { root.children.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    root.contains(window)
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    root.arrangement(context)
  }

  func neighbor(of id: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    root.path(to: id).flatMap { root.neighbor(at: $0, direction, context: context) }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    root.path(to: target).map { splitAxis(at: $0, context: context) }
  }

  private func splitAxis(at path: TreePath, context: LayoutContext) -> Orientation {
    var axis = context.monitorAxis ?? .horizontal
    var node = Node.container(root)
    for index in path {
      guard case .container(let parent) = node else { break }
      if parent.children.count == 2, context.participates(parent.children[1 - index].node) {
        axis = axis.opposite
      }
      node = parent.children[index].node
    }
    return axis
  }

  func pruned(keeping windows: Set<WindowID>) -> BSPLayout {
    var layout = self
    layout.root = root.pruned(keeping: windows)
    layout.root.normalize(alternatingOrientation: false)
    return layout
  }

  mutating func insert(
    _ id: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext
  ) {
    guard !isEmpty else {
      root = Container(
        orientation: context.monitorAxis ?? .horizontal, children: [Child(.window(id))])
      return
    }
    guard let anchor = neighbor ?? context.mostRecent(of: windows) ?? windows.last,
      let path = root.path(to: anchor), let index = path.last
    else { return }
    let axis = splitAxis(at: path, context: context)
    let before = side.map { $0 == .before } ?? context.settings.bsp.placesNewWindowFirst
    let pair = before ? [id, anchor] : [anchor, id]
    let split = Container(orientation: axis, children: pair.map { Child(.window($0)) })
    if root.children.count == 1 {
      root = split
    } else {
      root.modifyContainer(at: path.dropLast()) { $0.children[index].node = .container(split) }
    }
  }

  mutating func remove(_ id: WindowID, context: LayoutContext) {
    if root.remove(id) {
      root.normalize(alternatingOrientation: false)
    }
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
    let path = window.flatMap(root.path(to:))
    switch edit {
    case .move(let direction):
      guard let path else { throw .needsTiledWindow }
      return root.neighbor(at: path, direction, context: context).map { .swap(with: $0) }
        ?? .atEdge(direction)
    case .resize(let dimension, let amount):
      guard let path else { throw .needsTiledWindow }
      root.resize(at: path, dimension, amount, context: context)
    case .balanceSizes:
      root.balance()
    case .orientation(let orientations):
      guard let path else { throw .needsTiledWindow }
      root.turn(at: path.dropLast(), to: orientations)
    }
    return .done
  }

  mutating func resize(
    _ id: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    root.resize(id, from: origin, to: frame, laidOutAt: laidOut, context: context)
  }
}
