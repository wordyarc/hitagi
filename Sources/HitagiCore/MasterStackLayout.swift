struct MasterStackLayout: LayoutEngine {
  struct Tile: Hashable, Sendable, Codable {
    var window: WindowID
    var weight = 1.0
  }

  var tiles: [Tile]
  var size: Double?
  var count: Int?
  var orientation: Orientation?

  init(windows: [WindowID]) {
    tiles = windows.map { Tile(window: $0) }
  }
}

extension MasterStackLayout {
  var workspaceLayout: WorkspaceLayout { .masterStack(self) }

  var windows: [WindowID] {
    tiles.map(\.window)
  }

  var isEmpty: Bool { tiles.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    tiles.contains { $0.window == window }
  }

  func tree(_ context: LayoutContext) -> Container {
    let position = position(context)
    let split = split(context)
    let size = masterSize(context)
    let axis = position.orientation
    let areas = [
      area(tiles[..<split], weight: size, across: axis),
      area(tiles[split...], weight: 1 - size, across: axis),
    ]
    return Container(orientation: axis, children: position.isLast ? areas.reversed() : areas)
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    Arrangement(frames: tree(context).arrangement(context).frames)
  }

  func neighbor(of window: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    let tree = tree(context)
    return tree.path(to: window).flatMap { tree.neighbor(at: $0, direction, context: context) }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    contains(target) ? position(context).orientation.opposite : nil
  }

  func pruned(keeping windows: Set<WindowID>) -> MasterStackLayout {
    var layout = self
    layout.tiles.removeAll { !windows.contains($0.window) }
    return layout
  }

  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext
  ) {
    let index =
      neighbor.flatMap { self.index(of: $0) }.map { side == .before ? $0 : $0 + 1 }
      ?? (context.settings.masterStack.placesNewWindowInMaster ? 0 : tiles.count)
    regroup(context) { $0.tiles.insert(Tile(window: window), at: index) }
  }

  mutating func remove(_ window: WindowID, context: LayoutContext) {
    regroup(context) { $0.tiles.removeAll { $0.window == window } }
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    guard let a = index(of: first), let b = index(of: second) else { return }
    tiles[a].window = second
    tiles[b].window = first
  }

  mutating func promote(_ window: WindowID, context: LayoutContext) {
    let slots = tiles.indices.filter { context.tiled.contains(tiles[$0].window) }
    let order = slots.map { tiles[$0].window }
    guard order.contains(window) else { return }
    for (slot, id) in zip(slots, [window] + order.filter { $0 != window }) {
      tiles[slot].window = id
    }
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    guard let index = index(of: window) else { return }
    tiles[index].window = replacement
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    switch edit {
    case .move(let direction):
      guard let window, contains(window) else { throw .needsTiledWindow }
      return neighbor(of: window, direction, context: context).map { .swap(with: $0) }
        ?? .atEdge(direction)
    case .resize(let dimension, let amount):
      guard let path = window.flatMap({ tree(context).path(to: $0) }) else {
        throw .needsTiledWindow
      }
      reshape(context) { $0.resize(at: path, dimension, amount, context: context) }
    case .balanceSizes:
      size = nil
      for index in tiles.indices {
        tiles[index].weight = 1
      }
    case .orientation(let orientations):
      orientation = orientations.cycled(after: position(context).orientation)
    }
    return .done
  }

  mutating func apply(_ command: MasterStackCommand, context: LayoutContext) {
    switch command {
    case .size(let amount):
      size = clamped(amount.applied(to: masterSize(context)))
    case .count(let amount):
      let laidOut = max(tiles.count(where: { context.tiled.contains($0.window) }), 1)
      let current = min(masterCount(context), laidOut)
      let masters =
        switch amount {
        case .by(let delta): min(max(current + delta, 1), laidOut)
        case .to(let count): max(count, 1)
        }
      regroup(context) { $0.count = masters }
    }
  }

  mutating func resize(
    _ window: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    reshape(context) {
      $0.resize(window, from: origin, to: frame, laidOutAt: laidOut, context: context)
    }
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    let (old, new) = (previous.masterStack, context.settings.masterStack)
    if old.position != new.position {
      orientation = nil
    }
    if old.size != new.size {
      size = nil
    }
    if old.count != new.count {
      var before = context
      before.settings = previous
      regroup(context, since: before) { $0.count = nil }
    }
  }

  private func index(of window: WindowID) -> Int? {
    tiles.firstIndex { $0.window == window }
  }

  private func position(_ context: LayoutContext) -> MasterPosition {
    let configured =
      context.settings.masterStack.position ?? (context.monitorAxis == .vertical ? .top : .left)
    return orientation.map(configured.turned(to:)) ?? configured
  }

  private func masterSize(_ context: LayoutContext) -> Double {
    clamped(size ?? context.settings.masterStack.size)
  }

  private func masterCount(_ context: LayoutContext) -> Int {
    count ?? context.settings.masterStack.count
  }

  private func split(_ context: LayoutContext) -> Int {
    let count = masterCount(context)
    var masters = 0
    for (index, tile) in tiles.enumerated() where context.tiled.contains(tile.window) {
      masters += 1
      if masters == count {
        return index + 1
      }
    }
    return tiles.count
  }

  private func area(_ tiles: ArraySlice<Tile>, weight: Double, across axis: Orientation) -> Child {
    let children = tiles.map { Child(.window($0.window), weight: $0.weight) }
    return Child(
      .container(Container(orientation: axis.opposite, children: children)), weight: weight)
  }

  private mutating func regroup(
    _ context: LayoutContext, since previous: LayoutContext? = nil,
    _ change: (inout MasterStackLayout) -> Void
  ) {
    let masters = Set(tiles[..<split(previous ?? context)].map(\.window))
    change(&self)
    let split = split(context)
    for index in tiles.indices where masters.contains(tiles[index].window) != (index < split) {
      tiles[index].weight = 1
    }
  }

  private mutating func reshape(_ context: LayoutContext, _ change: (inout Container) -> Void) {
    let built = tree(context)
    var tree = built
    change(&tree)
    let (master, stack) = position(context).isLast ? (1, 0) : (0, 1)
    let weights = tree.children.map(\.weight)
    let total = weights.reduce(0, +)
    if weights != built.children.map(\.weight), total > 0 {
      size = clamped(weights[master] / total)
    }
    let tileWeights = [master, stack].flatMap { tree.container(at: [$0]).children.map(\.weight) }
    for (index, weight) in zip(tiles.indices, tileWeights) {
      tiles[index].weight = weight
    }
  }
}

private func clamped(_ size: Double) -> Double {
  min(max(size, 0.05), 0.95)
}
